"""WP-02 increment A, K3: on-demand intake through the signed agent channel (FSD 1.0 FU-1 steps 3-8, FU-2, FU-25 (3);
TFAI-DEC-R1A-002).

One isolated synthetic instance with one registered agent and three synthetic companies. The user tools are called as
the runtime calls them (tfai_api_call); the agent tools are signed in Python (operations/bk_agent_client.py) exactly as
K4 signs them and sent through the tfai_backup login as K2 sends them. The Drive observations are synthetic (the
receipt shape of tests/h2.py). The database clock is held (tfai_clock_override). Synthetic data only."""
import hashlib
import hmac
import io
import json
import os
import uuid
import zipfile
from datetime import datetime, timedelta, timezone

import psycopg
import pytest
from psycopg import errors

from operations import bk_agent_client as sig
from .b19_world import Inst
from .conftest import TEST_DRIVE_ACCOUNT, TEST_PROJECTS, set_data_class, synth_email
from .h2 import MY_DRIVE, fid, file_obs
from .test_wp09a_backup import binding_of, bk_login, out_json, register_agent

T0 = datetime(2026, 12, 18, 15, 0, 0, tzinfo=timezone.utc)
PDF, CSV = "application/pdf", "text/csv"
DOC, SHEET = "application/vnd.google-apps.document", "application/vnd.google-apps.spreadsheet"


def at(inst, when):
    inst.sql("INSERT INTO tfai_clock_override (id, at) VALUES (1, %s) ON CONFLICT (id) DO UPDATE SET at = EXCLUDED.at",
             [when])


def company(inst, name):
    owner = inst.user(f"owner-{name}")
    inst.manage("tfai_entitlement", "--email", owner["email"], "--grant", "COMPANY_CREATE")
    cid = inst.ok(owner, "company_create", legal_name=f"CO-{name} Synthetic")["company_id"]
    return {"name": name, "owner": owner, "cid": cid, "roots": {}}


@pytest.fixture(scope="module")
def iw(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp02-intake")
    inst = Inst("wp02", tmp).install().accept_inbox()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-wp02"), "--password-file", str(pw))
    code = register_agent(inst, "k4-intake", authority=False)
    at(inst, T0)
    w = {"inst": inst, "tmp": tmp, "cred": sig.parse_code(code), "binding": binding_of(inst)}
    w["cos"] = {n: company(inst, n) for n in ("A", "B", "C", "D", "E")}
    yield w


# ---------------------------------------------------------------- helpers
def ag(w, method, body, company="-", cred=None, when=T0, env=None):
    """One signed agent tool, committed; K3's answer {ok, result} or {ok: false, code}."""
    text = sig.body_text(body)
    env = env or sig.envelope(cred or w["cred"], method, text, company=company, ts=int(when.timestamp()))
    with psycopg.connect(bk_login(w["inst"])) as c:
        return sig.send(c, method, w["binding"], env, text)


def ok(res):
    assert res.get("ok") is True, res
    return res["result"]


def refused(res):
    assert res.get("ok") is False, res
    return res["code"]


def current_chains(inst):
    return {r[0]: r[1] for r in inst.sql("SELECT folder_id, chain FROM tfai_drive_root WHERE valid_to IS NULL")}


def bind(w, co):
    r = w["inst"].ok(co["owner"], "agent_bind", company_id=co["cid"])
    assert r["state"] in ("BOUND", "ALREADY_BOUND") and r["agent_id"] == w["cred"].agent_id, r
    return r


def request_root(w, co, role, parent=None, folder=None):
    folder = folder or fid(role.lower())
    q = w["inst"].ok(co["owner"], "drive_root_request", company_id=co["cid"], root=role, folder_id=folder)
    return q["request_id"], folder, [parent or fid("co"), MY_DRIVE]


def report_root(w, co, request_id, chain, folder=None, **over):
    f = {"mime_type": "application/vnd.google-apps.folder", "trashed": "false", "shared_drive": "false",
         "parent_count": "1", "chain": chain}
    f.update(folder or {})
    rep = {"company_id": co["cid"], "request_id": request_id, "folder": f, "current_chains": current_chains(w["inst"])}
    rep.update(over)
    return ag(w, "agent_roots", {"report": rep})


def roots(w, co, parent=None):
    """The company bound, and its Inbox and Processed roots registered through root requests and the agent's report."""
    if co["roots"]:
        return co["roots"]
    bind(w, co)
    for role in ("INBOX", "PROCESSED"):
        rid, folder, chain = request_root(w, co, role, parent=parent if role == "INBOX" else None)
        res = ok(report_root(w, co, rid, chain))
        assert res["state"] == "REGISTERED" and res["role"] == role, res
        co["roots"][role] = {"folder_id": folder, "chain": chain, "version": res["root_version"]}
    return co["roots"]


def versions(w, co):
    return {r[0]: r[1] for r in w["inst"].sql(
        "SELECT role, root_version FROM tfai_drive_root WHERE company_id = %s AND valid_to IS NULL "
        "AND role IN ('INBOX', 'PROCESSED')", [co["cid"]])}


def under(root):
    return [root["folder_id"], *root["chain"]]


def files(w, co, data, media=PDF, revision=None, inbox_id=None, copy_data=None, **meta):
    r = roots(w, co)
    inbox = file_obs(inbox_id or fid("in"), data, under(r["INBOX"]), media, revision, **meta)
    copy = file_obs(fid("cp"), data if copy_data is None else copy_data, under(r["PROCESSED"]), media)
    return inbox, copy


def reg_body(w, co, inbox, copy, name="Synthetic statement.pdf", request_id=None, receipt=None, **over):
    b = {"company_id": co["cid"], "receipt_id": receipt or str(uuid.uuid4()), "name": name,
         "verifier_version": "k4-intake-1", "release_digest": "0" * 64,
         "m1_at": (T0 - timedelta(minutes=1)).isoformat(), "m2_at": (T0 - timedelta(seconds=30)).isoformat(),
         "root_versions": versions(w, co), "inbox": inbox, "copy": copy}
    if request_id:
        b["request_id"] = request_id
    b.update(over)
    return b


def register(w, co, body):
    return ag(w, "agent_source_register", body, company=co["cid"])


def intake(w, co, **inp):
    return w["inst"].ok(co["owner"], "intake_request", company_id=co["cid"], **inp)


def run(w):
    return ok(ag(w, "agent_run_requests", {}))["requests"]


def progress(w, co, request_id, items=(), run_state=None):
    body = {"company_id": co["cid"], "request_id": request_id, "items": list(items)}
    if run_state:
        body["run_state"] = run_state
    return ag(w, "agent_intake_progress", body, company=co["cid"])


def status(w, co):
    return w["inst"].ok(co["owner"], "intake_status", company_id=co["cid"])


def last_refusal(inst):
    return inst.sql("SELECT company_id, detail FROM tfai_audit_event WHERE action = 'AGENT_REFUSED' ORDER BY id DESC "
                    "LIMIT 1")[0]


# ---------------------------------------------------------------- FU-1 step 3: binding and roots without a shell
@pytest.mark.req("SRC-007")
@pytest.mark.req("OPS-001")
def test_the_user_binds_the_agent_and_names_roots_that_the_agent_registers_with_the_r0_rules(iw):
    inst, a = iw["inst"], iw["cos"]["A"]
    assert inst.code(a["owner"], "intake_request", company_id=a["cid"]) == "E-INTAKE-NO-AGENT"  # bind first
    assert bind(iw, a)["state"] == "BOUND" and bind(iw, a)["state"] == "ALREADY_BOUND"
    # a root request waits for the agent's live reading; the agent sees it in its read of its bound companies
    rid, folder, chain = request_root(iw, a, "INBOX")
    seen = ok(ag(iw, "agent_roots", {}))
    mine = [c for c in seen["companies"] if c["company_id"] == a["cid"]][0]
    assert mine["root_requests"] == [{"request_id": rid, "role": "INBOX", "folder_id": folder}] and mine["roots"] == {}
    # a second request for the same role supersedes the pending one
    rid2, folder2, chain2 = request_root(iw, a, "INBOX")
    assert inst.sql("SELECT state FROM tfai_drive_root_request WHERE id = %s", [rid]) == [("SUPERSEDED",)]
    assert refused(report_root(iw, a, rid, chain)) == "E-ROOT-REQUEST"
    # a folder that is not a folder, or unreadable: refused and recorded; the request does not wait for ever
    res = ok(report_root(iw, a, rid2, chain2, folder={"mime_type": PDF}))
    assert res["state"] == "REFUSED" and res["code"] == "E-ROOT-INPUT", res
    rid3, folder3, chain3 = request_root(iw, a, "INBOX")
    assert ok(report_root(iw, a, rid3, chain3, folder={"status": "NOT_FOUND"}))["code"] == "E-ROOT-UNREADABLE"
    # the live reading registers the root with the R0 rules: version 1, then a root change increments it
    rid4, folder4, chain4 = request_root(iw, a, "INBOX")
    assert ok(report_root(iw, a, rid4, chain4)) == {"request_id": rid4, "state": "REGISTERED", "role": "INBOX",
                                                    "root_version": 1}
    rid5, folder5, chain5 = request_root(iw, a, "INBOX")
    assert ok(report_root(iw, a, rid5, chain5))["root_version"] == 2
    assert inst.sql("SELECT folder_id FROM tfai_drive_root WHERE company_id = %s AND role = 'INBOX' AND valid_to IS NULL",
                    [a["cid"]]) == [(folder5,)]
    # naming the current root again is not a new request
    assert inst.ok(a["owner"], "drive_root_request", company_id=a["cid"], root="INBOX", folder_id=folder5)["state"] == \
        "ALREADY_REGISTERED"
    rid6, folder6, chain6 = request_root(iw, a, "PROCESSED")
    ok(report_root(iw, a, rid6, chain6))
    a["roots"] = {"INBOX": {"folder_id": folder5, "chain": chain5}, "PROCESSED": {"folder_id": folder6, "chain": chain6}}
    # an overlapping root (the Inbox root inside the Processed root) is refused by the R0 overlap rule
    rid7, folder7, _ = request_root(iw, a, "INBOX")
    res = ok(report_root(iw, a, rid7, [folder6, *chain6]))
    assert res["state"] == "REFUSED" and res["code"] == "E-ROOT-OVERLAP", res
    # the status view shows the roots and the last requests; the Operator did nothing
    st = status(iw, a)
    assert st["roots"] == {"INBOX": {"folder_id": folder5, "version": 2}, "PROCESSED": {"folder_id": folder6, "version": 1}}
    assert [r["state"] for r in st["root_requests"]] == ["REFUSED", "REGISTERED", "REGISTERED", "REGISTERED"]
    acts = [r[0] for r in inst.sql("SELECT action FROM tfai_audit_event WHERE company_id = %s ORDER BY id", [a["cid"]])]
    assert {"AGENT_BOUND", "DRIVE_ROOT_REQUESTED", "DRIVE_ROOT_REGISTERED", "DRIVE_ROOT_REFUSED"} <= set(acts)


@pytest.mark.req("SRC-007")
def test_another_company_and_an_unbound_company_are_refused_with_e_agent_company(iw):
    inst, a, b = iw["inst"], iw["cos"]["A"], iw["cos"]["B"]
    roots(iw, a)
    inbox, copy = files(iw, a, b"synthetic statement A")
    # B is not bound: every company tool for B is refused, and the refusal is audited for B
    body = reg_body(iw, a, inbox, copy, company_id=b["cid"])
    assert refused(register(iw, b, body)) == "E-AGENT-COMPANY"
    assert last_refusal(inst) == (uuid.UUID(b["cid"]), {"code": "E-AGENT-COMPANY", "method": "agent_source_register"})
    assert refused(ag(iw, "agent_intake_progress", {"company_id": b["cid"], "request_id": str(uuid.uuid4())},
                      company=b["cid"])) == "E-AGENT-COMPANY"
    # B bound with its own roots: a file under A's Inbox root sent for B is refused, nothing recorded
    roots(iw, b)
    body = reg_body(iw, b, inbox, file_obs(fid("cp"), b"synthetic statement A", under(b["roots"]["PROCESSED"]), PDF))
    assert refused(register(iw, b, body)) == "E-AGENT-COMPANY"
    assert inst.sql("SELECT count(*) FROM tfai_source_record WHERE inbox_file_id = %s", [inbox["file_id"]]) == [(0,)]
    # the envelope's company and the body's must agree (FU-1 check 1)
    assert refused(ag(iw, "agent_source_register", reg_body(iw, a, inbox, copy), company=b["cid"])) == "E-AGENT-MALFORMED"
    # unbinding ends the binding and the company's open requests
    r = intake(iw, b)
    assert inst.ok(b["owner"], "agent_unbind", company_id=b["cid"])["state"] == "REVOKED"
    assert inst.sql("SELECT state, last_error FROM tfai_intake_request WHERE id = %s", [r["request_id"]]) == [
        ("FAILED", "E-AGENT-COMPANY")]
    assert refused(register(iw, b, body)) == "E-AGENT-COMPANY"
    bind(iw, b)


# ---------------------------------------------------------------- FU-2: one request, registration, outcome
@pytest.mark.req("INT-016")
@pytest.mark.req("YIN-006")
def test_a_request_is_coalesced_run_and_registers_inbox_files_with_receipts_and_nothing_further(iw):
    inst, a = iw["inst"], iw["cos"]["A"]
    roots(iw, a)
    r1 = intake(iw, a)
    assert r1["state"] == "REQUESTED" and r1["coalesced"] is False and r1["wake_due"] is True
    r2 = intake(iw, a)
    assert r2["request_id"] == r1["request_id"] and r2["coalesced"] is True  # a second click joins the open request
    rid = r1["request_id"]
    assert inst.sql("SELECT entry_point, scope, mode FROM tfai_intake_request WHERE id = %s", [rid]) == [
        ("AI_CHAT", "INBOX", "INCREMENTAL")]
    got = [q for q in run(iw) if q["request_id"] == rid]
    assert got == [{"request_id": rid, "company_id": a["cid"], "scope": "INBOX", "mode": "INCREMENTAL", "run_count": 1}]
    data1, data2 = b"date,amount\n2026-01-02,10.00\n", b"%PDF-1.4 synthetic invoice"
    in1, cp1 = files(iw, a, data1, media=CSV)
    in2, cp2 = files(iw, a, data2)
    listed = [{"file_id": f["file_id"], "revision": f["m1"]["head_revision"], "name": n}
              for f, n in ((in1, "bank.csv"), (in2, "invoice.pdf"))]
    res = ok(progress(iw, a, rid, listed))
    assert [i["state"] for i in res["items"]] == ["PENDING", "PENDING"] and res["request"]["files_seen"] == 2
    # registration: the H-2 rows with verifier_kind APPS_SCRIPT, processing NEW (WP-03 E: a CSV is a STATEMENT_CSV
    # source whose text the agent's parse sets; tests/test_wp03_formats.py)
    out = ok(register(iw, a, reg_body(iw, a, in1, cp1, name="bank.csv", request_id=rid)))
    assert out["outcome"] == "REGISTERED" and out["identity"] == "UNIQUE" and out["processing"] == "NEW", out
    sid = out["source_id"]
    assert inst.sql("SELECT integrity_state, evidence_class, processing_state, kind, blob_sha256, batch_id::text, "
                    "inbox_file_id, copy_file_id FROM tfai_source_record WHERE id = %s", [sid]) == [
        ("VERIFIED", "BYTE_IDENTICAL", "NEW", "STATEMENT_CSV", hashlib.sha256(data1).hexdigest(), rid, in1["file_id"],
         cp1["file_id"])]
    assert inst.sql("SELECT purpose, verifier_kind FROM tfai_verification_receipt WHERE source_id = %s", [sid]) == [
        ("ORIGINAL", "APPS_SCRIPT")]
    assert inst.sql("SELECT kind, binding_no FROM tfai_custody_binding WHERE source_id = %s", [sid]) == [("ORIGINAL", 1)]
    assert inst.sql("SELECT result FROM tfai_custody_observation WHERE source_id = %s", [sid]) == [("AVAILABLE",)]
    assert inst.sql("SELECT actor_kind, detail->>'verifier_kind' FROM tfai_audit_event WHERE action = 'SOURCE_VERIFIED' "
                    "AND subject_ref = %s", [f"source:{sid}"]) == [("SYSTEM", "APPS_SCRIPT")]
    # a lost response: the same receipt again, or a new receipt with the same proof, answers ALREADY_REGISTERED
    body = reg_body(iw, a, in1, cp1, name="bank.csv", request_id=rid)
    assert ok(register(iw, a, body))["outcome"] == "ALREADY_REGISTERED"
    assert ok(register(iw, a, body))["outcome"] == "ALREADY_REGISTERED"
    # the second file could not be read: one REJECTED source and one targeted item, nothing else
    rej = ok(register(iw, a, reg_body(iw, a, in2, cp2, name="invoice.pdf", request_id=rid,
                                      reject_reason="E-VERIFY-UNREADABLE")))
    assert rej["outcome"] == "REJECTED" and rej["reason"] == "E-VERIFY-UNREADABLE"
    assert inst.sql("SELECT integrity_state, integrity_reason FROM tfai_source_record WHERE id = %s", [rej["source_id"]]) \
        == [("REJECTED", "E-VERIFY-UNREADABLE")]
    assert inst.sql("SELECT code, risk, subject_type, evidence_refs->>'file_id' FROM tfai_exception WHERE subject_id = %s",
                    [rej["source_id"]]) == [("INTAKE_REJECTED", "MEDIUM", "SOURCE", in2["file_id"])]
    # a later run lists the registered revision as already done; the end of the run closes the request
    res = ok(progress(iw, a, rid, listed, run_state="DONE"))
    assert [i["state"] for i in res["items"]] == ["DONE", "DONE"]  # done in this request stays done
    assert res["request"] == {"state": "DONE", "files_seen": 2, "files_done": 2, "files_failed": 0}
    st = status(iw, a)["request"]
    assert st["state"] == "DONE" and st["capabilities"] == {
        "registration": "DELIVERED", "extraction": "INCOMPLETE_CAPABILITY_NOT_DELIVERED",
        "proposal": "INCOMPLETE_CAPABILITY_NOT_DELIVERED"}
    assert {(i["file_id"], i["outcome"]) for i in st["items"]} == {(in1["file_id"], "REGISTERED"),
                                                                   (in2["file_id"], "REJECTED")}
    # a closed request takes no more work; a new request is a new run that skips what is registered (INCREMENTAL)
    assert refused(progress(iw, a, rid, listed)) == "E-INTAKE-CLOSED"
    r3 = intake(iw, a)
    assert r3["request_id"] != rid and r3["coalesced"] is False
    res = ok(progress(iw, a, r3["request_id"], listed[:1]))
    assert res["items"][0]["state"] == "SKIPPED_REGISTERED"
    assert inst.ok(a["owner"], "intake_cancel", company_id=a["cid"], request_id=r3["request_id"])["state"] == "CANCELLED"
    a["registered"] = (in1, cp1, sid)


@pytest.mark.req("SRC-007")
def test_a_file_of_the_payroll_folder_is_registered_and_its_numbers_are_masked(iw):
    """Folder 26 is read since WP-14 (Owner, 2026-12-24); until head 50 it was left alone (OD-079)."""
    inst, a = iw["inst"], iw["cos"]["A"]
    roots(iw, a)
    rid = intake(iw, a)["request_id"]
    f, c = files(iw, a, b"%PDF-1.4 synthetic payroll")
    ok(progress(iw, a, rid, [{"file_id": f["file_id"], "revision": f["m1"]["head_revision"], "name": "x.pdf",
                              "folder": "2026/26-Timesheet-Payroll"}]))
    sid = ok(register(iw, a, reg_body(iw, a, f, c, request_id=rid)))["source_id"]
    assert inst.sql("SELECT tfai_source_folder_kind(%s, %s), tfai_source_sin_mask(%s, %s, 'SIN 046 454 286, 80 hours')", [a["cid"], sid, a["cid"], sid]) == [
        ("TIMESHEET_PAYROLL", "SIN *** *** 286, 80 hours")]
    assert inst.ok(a["owner"], "intake_cancel", company_id=a["cid"], request_id=rid)["state"] == "CANCELLED"


@pytest.mark.req("INT-016")
def test_duplicates_changed_files_and_receipt_conflicts_are_targeted_items_never_silent(iw):
    inst, a = iw["inst"], iw["cos"]["A"]
    in1, cp1, sid = a["registered"]
    data1 = b"date,amount\n2026-01-02,10.00\n"
    # the same bytes under another Inbox file: not registered again, one item against the first source
    in3, cp3 = files(iw, a, data1, media=CSV)
    dup = ok(register(iw, a, reg_body(iw, a, in3, cp3, name="bank copy.csv")))
    assert dup["outcome"] == "DUPLICATE" and dup["related_source_id"] == sid
    assert inst.sql("SELECT count(*) FROM tfai_source_record WHERE inbox_file_id = %s", [in3["file_id"]]) == [(0,)]
    assert inst.sql("SELECT code FROM tfai_exception WHERE subject_id = %s ORDER BY raised_at", [sid]) == [
        ("DUPLICATE_SUSPECTED",)]
    assert ok(register(iw, a, reg_body(iw, a, in3, cp3, name="bank copy.csv")))["outcome"] == "ALREADY_DUPLICATE"
    # a new revision of a registered Inbox file is not a second live source: a rejection with its own item
    in1b = file_obs(in1["file_id"], b"date,amount\n2026-01-02,11.00\n", in1["m1"]["chain"], CSV)
    cp1b = file_obs(fid("cp"), b"date,amount\n2026-01-02,11.00\n", cp1["m1"]["chain"], CSV)
    ch = ok(register(iw, a, reg_body(iw, a, in1b, cp1b, name="bank.csv")))
    assert ch["outcome"] == "REJECTED" and ch["reason"] == "E-INBOX-FILE-CHANGED"
    assert ch["source_id"] == sid  # the live source's item; the registered bytes stay as they are
    assert inst.sql("SELECT code FROM tfai_exception WHERE subject_id = %s ORDER BY raised_at, code", [sid]) == [
        ("DUPLICATE_SUSPECTED",), ("INBOX_FILE_CHANGED",)]
    # the same revision with other bytes: the first receipt stands, E-RECEIPT-CONFLICT with a HIGH item, committed
    bad = file_obs(in1["file_id"], b"other bytes", in1["m1"]["chain"], CSV, revision=in1["m1"]["head_revision"])
    badc = file_obs(fid("cp"), b"other bytes", cp1["m1"]["chain"], CSV)
    res = register(iw, a, reg_body(iw, a, bad, badc, name="bank.csv"))
    assert refused(res) == "E-RECEIPT-CONFLICT" and res["exception_id"]
    assert inst.sql("SELECT code, risk FROM tfai_exception WHERE id = %s", [res["exception_id"]]) == [
        ("RECEIPT_CONFLICT", "HIGH")]
    assert inst.sql("SELECT blob_sha256 FROM tfai_source_record WHERE id = %s", [sid]) == [
        (hashlib.sha256(data1).hexdigest(),)]
    # a receipt id reused for another file is a conflict too
    in4, cp4 = files(iw, a, b"fresh synthetic bytes")
    body = reg_body(iw, a, in4, cp4)
    ok(register(iw, a, body))
    in5, cp5 = files(iw, a, b"more synthetic bytes")
    assert refused(register(iw, a, reg_body(iw, a, in5, cp5, receipt=body["receipt_id"]))) == "E-RECEIPT-CONFLICT"


@pytest.mark.req("INT-016")
def test_file_checks_are_k3s_the_caller_names_no_evidence_class_and_google_files_take_the_native_path(iw):
    inst, a = iw["inst"], iw["cos"]["A"]
    cases = [
        (dict(trashed="true"), "E-VERIFY-TRASHED"),
        (dict(parent_count="2"), "E-VERIFY-CHAIN"),
        (dict(mime_type="application/x-msdownload"), "E-VERIFY-TYPE"),
        (dict(size="20971521"), "E-FMT-SIZE"),
    ]
    for meta, want in cases:
        data = os.urandom(32)
        inbox, copy = files(iw, a, data, **meta)
        copy["m1"].update({k: v for k, v in meta.items() if k == "mime_type"})
        copy["m2"] = dict(copy["m1"])
        res = ok(register(iw, a, reg_body(iw, a, inbox, copy)))
        assert res["outcome"] == "REJECTED" and res["reason"] == want, (meta, res)
    # bytes that differ from Drive's checksum, a copy that differs from the original
    inbox, copy = files(iw, a, b"abc", md5="0" * 32)
    assert ok(register(iw, a, reg_body(iw, a, inbox, copy)))["reason"] == "E-VERIFY-CHECKSUM"
    inbox, copy = files(iw, a, b"abc1", copy_data=b"abc2")
    assert ok(register(iw, a, reg_body(iw, a, inbox, copy)))["reason"] == "E-VERIFY-COPY-DIFFERS"
    # changed during the read (M1 <> M2): nothing recorded, retried at the next run
    inbox, copy = files(iw, a, b"moving")
    inbox["m2"] = dict(inbox["m1"], head_revision="rev-later")
    assert ok(register(iw, a, reg_body(iw, a, inbox, copy))) == {"outcome": "RETRY", "reason": "E-VERIFY-UNSTABLE"}
    assert inst.sql("SELECT count(*) FROM tfai_intake_receipt WHERE inbox_file_id = %s", [inbox["file_id"]]) == [(0,)]
    # the evidence class is K3's (FU-25 (3)); a Google Docs Editors file has no bytes to prove
    inbox, copy = files(iw, a, b"class")
    assert refused(register(iw, a, reg_body(iw, a, inbox, copy, evidence_class="BYTE_IDENTICAL"))) == "E-METHOD-NOT-CALLER"
    inbox, copy = files(iw, a, b"native", media=DOC)
    assert refused(register(iw, a, reg_body(iw, a, inbox, copy))) == "E-NATIVE-PATH"
    # an unknown key in the body is malformed (FU-1 check 1), before any company check
    inbox, copy = files(iw, a, b"extra")
    assert refused(register(iw, a, reg_body(iw, a, inbox, copy, extra=1))) == "E-AGENT-MALFORMED"


@pytest.mark.req("INT-016")
def test_a_root_changed_during_a_run_fails_the_item_and_the_request(iw):
    inst, c = iw["inst"], iw["cos"]["C"]
    roots(iw, c)
    r = intake(iw, c)
    inbox, copy = files(iw, c, b"synthetic C file")
    stale = reg_body(iw, c, inbox, copy, request_id=r["request_id"])
    rid, folder, chain = request_root(iw, c, "INBOX")  # the user moves the Inbox root during the run
    ok(report_root(iw, c, rid, chain))
    assert refused(register(iw, c, stale)) == "E-ROOT-NOT-CURRENT"
    assert inst.sql("SELECT state, last_error FROM tfai_intake_request WHERE id = %s", [r["request_id"]]) == [
        ("FAILED", "E-ROOT-NOT-CURRENT")]
    assert inst.sql("SELECT state, error_code FROM tfai_intake_item WHERE request_id = %s", [r["request_id"]]) == [
        ("FAILED", "E-ROOT-NOT-CURRENT")]
    assert last_refusal(inst) == (uuid.UUID(c["cid"]), {"code": "E-ROOT-NOT-CURRENT", "method": "agent_source_register"})
    c["roots"] = {}  # re-read from the registry
    c["roots"] = {k: {"folder_id": v[0], "chain": v[1]} for k, v in
                  {r_[0]: (r_[1], r_[2]) for r_ in inst.sql("SELECT role, folder_id, chain FROM tfai_drive_root "
                                                            "WHERE company_id = %s AND valid_to IS NULL", [c["cid"]])}
                  .items()}


# ---------------------------------------------------------------- FU-25 (3): Google Docs and Sheets
def artifact(w, co, kind, data):
    p = under(roots(w, co)["PROCESSED"])
    return {"kind": kind, "file_id": fid(kind.lower()), "revision": f"rev-{uuid.uuid4().hex[:8]}", "size": len(data),
            "sha256": hashlib.sha256(data).hexdigest(), "md5": hashlib.md5(data).hexdigest(),  # noqa: S324
            "drive_md5": hashlib.md5(data).hexdigest(), "chain": p}  # noqa: S324


def native(w, co, mime=DOC, version=7, file_id=None):
    n = {"file_id": file_id or fid("doc"), "version": version, "modified_time": "2026-12-18T14:58:00.000Z",
         "mime_type": mime, "name": "Board minutes", "trashed": "false", "parent_count": "1", "shared_drive": "false",
         "chain": under(roots(w, co)["INBOX"])}
    n["m4"] = {"version": version, "modified_time": n["modified_time"]}
    return n


def record(w, co, n, art):
    return ag(w, "agent_native_export_record",
              {"company_id": co["cid"], "file_id": n["file_id"], "version": n["version"], "kind": art["kind"],
               "native": {k: v for k, v in n.items() if k != "m4"},
               "artifact": {k: art[k] for k in ("file_id", "size", "sha256", "md5", "chain")}}, company=co["cid"])


def receipts(w, co, n, **extra):
    """N2: the export receipts K3 holds for (file id, version); no artifact in the body."""
    return ag(w, "agent_native_export_record",
              {"company_id": co["cid"], "file_id": n["file_id"], "version": n["version"],
               "native": {k: v for k, v in n.items() if k != "m4"}, **extra}, company=co["cid"])


def native_body(w, co, n, arts, **over):
    b = {"company_id": co["cid"], "receipt_id": str(uuid.uuid4()), "verifier_version": "k4-intake-1",
         "release_digest": "0" * 64, "n1_at": (T0 - timedelta(minutes=2)).isoformat(),
         "n4_at": (T0 - timedelta(minutes=1)).isoformat(), "root_versions": versions(w, co), "native": n,
         "artifacts": arts}
    b.update(over)
    return b


@pytest.mark.req("INT-018")
def test_a_google_doc_version_is_registered_from_its_receipted_exports_as_native_export(iw):
    inst, a = iw["inst"], iw["cos"]["A"]
    n = native(iw, a)
    pdf, docx = artifact(iw, a, "PDF", b"%PDF synthetic export"), artifact(iw, a, "DOCX", b"PK synthetic docx")
    assert ok(receipts(iw, a, n)) == {"outcome": "RECEIPTS", "receipts": []}  # N2 of a first run: export every kind
    assert ok(record(iw, a, n, pdf))["outcome"] == "RECORDED"
    # N2 after an interruption between the two exports: only the receipted PDF is reused
    assert ok(receipts(iw, a, n)) == {"outcome": "RECEIPTS", "receipts": [
        {"kind": "PDF", "artifact_file_id": pdf["file_id"], "size": pdf["size"], "sha256": pdf["sha256"],
         "md5": pdf["md5"]}]}
    assert ok(receipts(iw, a, n, kind="DOCX"))["receipts"] == []
    assert ok(record(iw, a, n, docx))["outcome"] == "RECORDED"
    assert [r["kind"] for r in ok(receipts(iw, a, n))["receipts"]] == ["DOCX", "PDF"]
    # the lookup keeps the company and root checks: another company's caller, or a file outside the Inbox root
    # the lookup keeps K3's checks of the native file: outside the Inbox root, or not a Google Doc or Sheet
    assert refused(receipts(iw, a, dict(n, chain=under(roots(iw, a)["PROCESSED"])))) == "E-VERIFY-CHAIN"
    assert refused(receipts(iw, a, dict(n, mime_type="application/pdf"))) == "E-VERIFY-TYPE"
    assert ok(record(iw, a, n, pdf))["outcome"] == "ALREADY_RECORDED"
    other = dict(pdf, sha256="1" * 64)
    assert refused(record(iw, a, n, other)) == "E-RECEIPT-CONFLICT"  # the first receipt stands
    assert refused(record(iw, a, n, dict(artifact(iw, a, "XLSX", b"x")))) == "E-VERIFY-TYPE"  # not an export of a Doc
    big = artifact(iw, a, "PDF", b"x")
    big["size"] = 10485761
    assert refused(record(iw, a, native(iw, a), big)) == "E-EXPORT-LIMIT"
    # N4 saw another version: nothing registered, the next run starts again
    moved = dict(n, m4={"version": 8, "modified_time": n["modified_time"]})
    assert ok(ag(iw, "agent_native_source_register", native_body(iw, a, moved, [pdf, docx]), company=a["cid"])) == {
        "outcome": "RETRY", "reason": "E-NATIVE-CHANGED"}
    # an artifact that is not the receipted one, or that Drive holds with another checksum: unanchored
    assert refused(ag(iw, "agent_native_source_register",
                      native_body(iw, a, n, [pdf, dict(docx, drive_md5="0" * 32)]), company=a["cid"])) == \
        "E-EXPORT-UNANCHORED"
    assert refused(ag(iw, "agent_native_source_register", native_body(iw, a, n, [pdf]), company=a["cid"])) == \
        "E-VERIFY-INPUT"  # every kind of the type
    res = ok(ag(iw, "agent_native_source_register", native_body(iw, a, n, [pdf, docx]), company=a["cid"]))
    assert res["outcome"] == "REGISTERED" and res["evidence_class"] == "NATIVE_EXPORT" and res["version"] == 7
    sid = res["source_id"]
    assert inst.sql("SELECT evidence_class, integrity_state, media_type, inbox_file_id, copy_file_id, blob_sha256 "
                    "FROM tfai_source_record WHERE id = %s", [sid]) == [
        ("NATIVE_EXPORT", "VERIFIED", DOC, n["file_id"], pdf["file_id"], pdf["sha256"])]
    assert inst.sql("SELECT kind FROM tfai_source_derived WHERE source_id = %s ORDER BY kind", [sid]) == [("DOCX",), ("PDF",)]
    assert inst.sql("SELECT purpose, verifier_kind FROM tfai_verification_receipt WHERE source_id = %s", [sid]) == [
        ("NATIVE_EXPORT", "APPS_SCRIPT")]
    assert inst.sql("SELECT kind, binding_no FROM tfai_custody_binding WHERE source_id = %s", [sid]) == [
        ("NATIVE_EXPORT", 1)]
    # the same (file, version) again: the same artifacts -> ALREADY_REGISTERED; other artifacts -> conflict, committed
    assert ok(ag(iw, "agent_native_source_register", native_body(iw, a, n, [pdf, docx]), company=a["cid"]))[
        "outcome"] == "ALREADY_REGISTERED"
    # the next version is a source of its own (one live source per version, not per file)
    n8 = dict(native(iw, a, version=8, file_id=n["file_id"]))
    pdf8, docx8 = artifact(iw, a, "PDF", b"%PDF v8"), artifact(iw, a, "DOCX", b"PK v8")
    for art in (pdf8, docx8):
        ok(record(iw, a, n8, art))
    res8 = ok(ag(iw, "agent_native_source_register", native_body(iw, a, n8, [pdf8, docx8]), company=a["cid"]))
    assert res8["outcome"] == "REGISTERED" and res8["source_id"] != sid
    # a Sheet is exported to XLSX only; evidence class from the caller is refused
    s = native(iw, a, mime=SHEET, version=3)
    x = artifact(iw, a, "XLSX", b"PK synthetic xlsx")
    ok(record(iw, a, s, x))
    assert refused(ag(iw, "agent_native_source_register", native_body(iw, a, s, [x], evidence_class="NATIVE_EXPORT"),
                      company=a["cid"])) == "E-METHOD-NOT-CALLER"
    assert ok(ag(iw, "agent_native_source_register", native_body(iw, a, s, [x]), company=a["cid"]))["outcome"] == \
        "REGISTERED"


# ---------------------------------------------------------------- SRC-009: the CPA common parent
@pytest.mark.req("SRC-009")
def test_a_common_parent_is_listed_never_registered_and_its_files_are_reported_unassigned(iw):
    inst, d, e = iw["inst"], iw["cos"]["D"], iw["cos"]["E"]
    parent = fid("common")
    roots(iw, d, parent=parent)
    roots(iw, e, parent=parent)
    seen = ok(ag(iw, "agent_roots", {}))
    common = [p for p in seen["common_parents"] if p["folder_id"] == parent]
    assert common == [{"folder_id": parent, "roots": sorted([d["roots"]["INBOX"]["folder_id"],
                                                             e["roots"]["INBOX"]["folder_id"]])}]
    # the common parent itself as a root: it holds two current roots, refused by the R0 overlap rule
    rid, folder, _ = request_root(iw, d, "INBOX", folder=parent)
    assert ok(report_root(iw, d, rid, [MY_DRIVE]))["code"] == "E-ROOT-OVERLAP"
    # a file in the common parent is reported UNASSIGNED on an installation-unassigned request, with one item
    r = intake(iw, d, scope="INSTALLATION_UNASSIGNED")
    f = fid("loose")
    rep = {"company_id": d["cid"], "request_id": r["request_id"], "code": "UNASSIGNED", "file_id": f,
           "name": "unsorted scan.pdf", "detail": {"parent_id": parent}}
    out = ok(ag(iw, "agent_report_exception", rep, company=d["cid"]))
    assert out["outcome"] == "REPORTED" and out["exception_id"]
    assert ok(ag(iw, "agent_report_exception", rep, company=d["cid"]))["outcome"] == "ALREADY_REPORTED"
    assert inst.sql("SELECT code, subject_type FROM tfai_exception WHERE id = %s", [out["exception_id"]]) == [
        ("UNASSIGNED_FILE", "INTAKE_REQUEST")]
    assert [x["code"] for x in status(iw, d)["reports"]] == ["UNASSIGNED"]
    # UNASSIGNED belongs to an installation-unassigned request only; it is never a registration
    r2 = intake(iw, d)
    assert refused(ag(iw, "agent_report_exception", dict(rep, request_id=r2["request_id"], file_id=fid("x")),
                      company=d["cid"])) == "E-INTAKE-REPORT"
    assert inst.sql("SELECT count(*) FROM tfai_source_record WHERE inbox_file_id = %s", [f]) == [(0,)]


# ---------------------------------------------------------------- FU-2 step 1: the wake-up
def wake(w, request_id, report=None):
    with psycopg.connect(bk_login(w["inst"]), autocommit=True) as c:
        return c.execute("SELECT tfai_bk.intake_wake(%s::jsonb, %s::uuid, %s)",
                         [json.dumps(w["binding"]), request_id, report]).fetchone()[0]


@pytest.mark.req("INT-016")
def test_the_wake_up_is_signed_sent_at_most_every_five_minutes_and_three_times_then_process_now(iw):
    inst, e = iw["inst"], iw["cos"]["E"]
    roots(iw, e)
    r = intake(iw, e)
    rid = r["request_id"]
    assert ok(wake(iw, rid)) == {"request_id": rid, "due": False, "process_now": True, "reason": "NO_WEBAPP_URL"}
    url = "https://script.google.com/macros/s/SYNdeployment0000000000/exec"
    assert refused(ag(iw, "agent_roots", {"webapp_url": "https://example.invalid/exec"})) == "E-AGENT-WEBAPP-URL"
    ok(ag(iw, "agent_roots", {"webapp_url": url}))
    res = ok(wake(iw, rid))
    assert res["due"] is True and res["attempt"] == 1 and res["url"] == url
    body = res["body"]
    assert set(body) == {"agent_id", "ts", "nonce", "sig"} and body["agent_id"] == iw["cred"].agent_id
    msg = "\n".join(["TFAI-WAKE-1", body["agent_id"], body["ts"], body["nonce"]])
    assert body["sig"] == hmac.new(iw["cred"].key, msg.encode(), hashlib.sha256).hexdigest()
    assert ok(wake(iw, rid, "SENT")) == {"request_id": rid, "wake": "SENT"}
    assert inst.sql("SELECT state, wake_attempts FROM tfai_intake_request WHERE id = %s", [rid]) == [("WAKE_SENT", 1)]
    assert refused(wake(iw, rid, "SENT")) == "E-INTAKE-WAKE"  # one report per attempt
    assert ok(wake(iw, rid))["due"] is False  # within five minutes
    for n in (2, 3):
        at(inst, T0 + timedelta(minutes=6 * (n - 1)))
        assert ok(wake(iw, rid))["attempt"] == n
        ok(wake(iw, rid, "FAILED"))
    at(inst, T0 + timedelta(minutes=30))
    assert ok(wake(iw, rid)) == {"request_id": rid, "due": False, "process_now": True}
    assert status(iw, e)["request"]["process_now"] is True
    at(inst, T0)
    # the agent's run resets the attempts; a wrong build binding is refused first
    run(iw)
    assert inst.sql("SELECT state, wake_attempts FROM tfai_intake_request WHERE id = %s", [rid]) == [("RUNNING", 0)]
    assert refused(wake({**iw, "binding": {**iw["binding"], "schema_head_min": 7, "schema_head_max": 7}}, rid)) == \
        "E-BINDING-MISMATCH"
    inst.ok(e["owner"], "intake_cancel", company_id=e["cid"], request_id=rid)


# ---------------------------------------------------------------- revocation and compliance
@pytest.mark.req("SRC-007")
def test_revoking_the_agent_revokes_every_binding_and_fails_open_requests(iw):
    inst = iw["inst"]
    b2 = register_agent(inst, "k4-intake-2", authority=False)
    cred2 = sig.parse_code(b2)
    co = company(inst, "R")
    inst.ok(co["owner"], "agent_bind", company_id=co["cid"], agent_id=cred2.agent_id)
    assert inst.code(co["owner"], "agent_bind", company_id=co["cid"], agent_id=iw["cred"].agent_id) == "E-AGENT-BOUND"
    r = intake(iw, co)
    out_json(inst.manage("tfai_bk", "agent-revoke", "--agent", cred2.agent_id))
    assert inst.sql("SELECT status, revoke_reason FROM tfai_agent_binding WHERE agent_id = %s", [cred2.agent_id]) == [
        ("REVOKED", "AGENT_REVOKED")]
    assert inst.sql("SELECT state, last_error FROM tfai_intake_request WHERE id = %s", [r["request_id"]]) == [
        ("FAILED", "E-AGENT-REVOKED")]
    assert refused(ag(iw, "agent_run_requests", {}, cred=cred2)) == "E-AGENT-REVOKED"
    # a binding row changes once and is never deleted
    with pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
        inst.sql("UPDATE tfai_agent_binding SET status = 'ACTIVE' WHERE agent_id = %s", [cred2.agent_id])
    with pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
        inst.sql("DELETE FROM tfai_agent_binding WHERE agent_id = %s", [cred2.agent_id])


@pytest.mark.req("SRC-007")
def test_agent_registration_needs_the_owners_agent_intake_compliance_decision(iw):
    """A path never decided is UNDECIDED (tfai_compliance_status reads the last decision that names it); here the Owner
    records AGENT_INTAKE as UNRESOLVED, which refuses like an undecided path."""
    inst, a = iw["inst"], iw["cos"]["A"]
    paths = {p: "PERMITTED" for p in ("AI_DRIVE_CONNECTOR", "OPERATOR_COPY", "VERIFIER", "EXPORT_WRITER",
                                      "DATABASE_RETENTION", "INDEPENDENT_BACKUP", "DISCONNECTION_HANDLING")}
    record = ("INSERT INTO tfai_compliance_event (kind, decided_by_id, paths, google_account, cloud_project_ids, reason) "
              "SELECT 'DECIDE', min(id), %s::jsonb, %s, %s::jsonb, 'synthetic' FROM auth_user")
    inst.sql(record, [json.dumps({**paths, "AGENT_INTAKE": "UNRESOLVED"}), TEST_DRIVE_ACCOUNT, json.dumps(TEST_PROJECTS)])
    try:
        inbox, copy = files(iw, a, b"needs a decision")
        assert refused(register(iw, a, reg_body(iw, a, inbox, copy))) == "E-COMPLIANCE-UNRESOLVED"
        assert inst.sql("SELECT count(*) FROM tfai_source_record WHERE inbox_file_id = %s", [inbox["file_id"]]) == [(0,)]
    finally:
        inst.sql(record, [json.dumps({**paths, "AGENT_INTAKE": "PERMITTED"}), TEST_DRIVE_ACCOUNT,
                          json.dumps(TEST_PROJECTS)])


@pytest.mark.req("SRC-007")
def test_before_real_data_admission_the_agent_registers_nothing_in_an_ordinary_company(iw):
    """H-2 §11 / §4.2 data-class gate: while the instance is SYNTHETIC, an ordinary company takes no new evidence. The
    agent inserts its source PENDING and verifies it in the same call; the gate's UPDATE trigger refuses the VERIFIED
    step whatever the session, so the agent path is gated like the runtime path (E-DATA-CLASS), nothing is kept."""
    inst, a = iw["inst"], iw["cos"]["A"]
    set_data_class(inst.super_url(), "SYNTHETIC")
    try:
        w = {**iw, "binding": binding_of(inst)}  # the installation binding covers the instance record (WP-09a)
        inbox, copy = files(w, a, b"before admission")
        assert refused(register(w, a, reg_body(w, a, inbox, copy))) == "E-DATA-CLASS"
        assert inst.sql("SELECT count(*) FROM tfai_source_record WHERE inbox_file_id = %s", [inbox["file_id"]]) == [(0,)]
        # from WP-03 (E1) a ZIP is an accepted intake type, so it too ends E-DATA-CLASS with nothing kept, not
        # E-VERIFY-TYPE (the QA intake run's expectation, release/qa/qa_run.sh phase 9)
        zbuf = io.BytesIO()
        with zipfile.ZipFile(zbuf, "w") as z:
            z.writestr("member.pdf", b"%PDF-1.4 synthetic member before admission")
        inbox, copy = files(w, a, zbuf.getvalue(), media="application/zip")
        assert refused(register(w, a, reg_body(w, a, inbox, copy, name="Synthetic archive.zip"))) == "E-DATA-CLASS"
        assert inst.sql("SELECT count(*) FROM tfai_source_record WHERE inbox_file_id = %s", [inbox["file_id"]]) == [(0,)]
        assert inst.sql("SELECT count(*) FROM tfai_intake_receipt WHERE inbox_file_id = %s AND outcome = 'REJECTED'",
                        [inbox["file_id"]]) == [(0,)]
    finally:
        set_data_class(inst.super_url(), "REAL")


@pytest.mark.req("SRC-007")
@pytest.mark.req("INT-016")
def test_before_real_data_admission_nothing_of_a_file_is_kept_for_an_ordinary_company(iw):
    """R1A2-REV-008: the data-class gate of the agent path runs before anything about a file is written. While the
    instance is SYNTHETIC, an ordinary company keeps no source (live or REJECTED), no intake receipt, no native export
    receipt and no file name; its request keeps its state and counts, its items and reports only the opaque file id,
    revision and code. The refusals that used to reach the gate late (a pre-check rejection, an export receipt) are
    refused first. Red before the correction: the unsupported file left a REJECTED source and receipt, the export a
    native export receipt, and every item and report its file name."""
    inst, d = iw["inst"], iw["cos"]["D"]
    roots(iw, d)
    set_data_class(inst.super_url(), "SYNTHETIC")
    try:
        w = {**iw, "binding": binding_of(inst)}
        rid = intake(w, d)["request_id"]
        good_in, good_cp = files(w, d, b"%PDF-1.4 synthetic before admission")
        bad_in, bad_cp = files(w, d, b"MZ synthetic", media="application/x-msdownload")
        n = native(w, d)
        listed = [{"file_id": f["file_id"], "revision": f["m1"]["head_revision"], "name": "Client statement.pdf"}
                  for f in (good_in, bad_in)]
        ok(progress(w, d, rid, listed))
        assert refused(register(w, d, reg_body(w, d, good_in, good_cp, name="Client statement.pdf",
                                               request_id=rid))) == "E-DATA-CLASS"
        assert refused(register(w, d, reg_body(w, d, bad_in, bad_cp, name="Client tool.exe",
                                               request_id=rid))) == "E-DATA-CLASS"
        assert refused(record(w, d, n, artifact(w, d, "PDF", b"%PDF-1.4 synthetic export"))) == "E-DATA-CLASS"
        assert refused(ag(w, "agent_native_source_register", native_body(w, d, n, [], request_id=rid),
                          company=d["cid"])) \
            == "E-DATA-CLASS"
        rep = ok(ag(w, "agent_report_exception", {"company_id": d["cid"], "request_id": rid, "code": "COPY_DUPLICATES",
                                                   "file_id": good_in["file_id"], "name": "Client statement.pdf",
                                                   "detail": {"copies": 2}}, company=d["cid"]))
        assert rep["outcome"] == "REPORTED"
        files_ = [good_in["file_id"], bad_in["file_id"], n["file_id"]]
        for table, col in (("tfai_source_record", "inbox_file_id"), ("tfai_intake_receipt", "inbox_file_id"),
                           ("tfai_native_export_receipt", "file_id"), ("tfai_native_source", "file_id")):
            assert inst.sql(f"SELECT count(*) FROM {table} WHERE company_id = %s AND {col} = ANY(%s)",  # noqa: S608
                            [d["cid"], files_]) == [(0,)], table
        assert inst.sql("SELECT count(*) FROM tfai_source_record WHERE company_id = %s", [d["cid"]]) == [(0,)]
        assert inst.sql("SELECT file_id, name, state, error_code FROM tfai_intake_item WHERE request_id = %s "
                        "ORDER BY file_id", [rid]) == sorted([(f, "", "FAILED", "E-DATA-CLASS") for f in files_])
        assert inst.sql("SELECT name, detail FROM tfai_intake_report WHERE request_id = %s", [rid]) == [("", {})]
        # the refusal audit names the code and the method, never the file
        details = [r[0] for r in inst.sql("SELECT detail FROM tfai_audit_event WHERE company_id = %s "
                                          "AND action = 'AGENT_REFUSED'", [d["cid"]])]
        assert details and all(set(x) == {"code", "method"} for x in details), details
        res = ok(progress(w, d, rid, [], run_state="DONE"))
        assert res["request"] == {"state": "FAILED", "files_seen": 3, "files_done": 0, "files_failed": 3}
    finally:
        set_data_class(inst.super_url(), "REAL")


@pytest.mark.req("INT-016")
@pytest.mark.req("YIN-006")
def test_a_request_whose_every_item_failed_closes_failed_and_one_done_item_closes_it_done(iw):
    """FSD 1.0 FU-2 request states (R1A2-REV-012): the end of a run closes the request FAILED with E-INTAKE-ALL-FAILED
    when every item failed, and DONE when at least one item is done. The all-failed state surfaced only in the Owner's
    QA run at 3eaea95; this is its regression."""
    inst, e = iw["inst"], iw["cos"]["E"]
    roots(iw, e)
    rid = intake(iw, e)["request_id"]
    bad = [{"file_id": fid("x"), "revision": f"r{k}", "name": f"bad-{k}.zip", "step": "READ", "state": "FAILED",
            "error_code": "E-CONTAINER-LIMIT"} for k in range(3)]
    res = ok(progress(iw, e, rid, bad, run_state="DONE"))
    assert res["request"] == {"state": "FAILED", "files_seen": 3, "files_done": 0, "files_failed": 3}
    assert inst.sql("SELECT state, last_error FROM tfai_intake_request WHERE id = %s", [rid]) == [
        ("FAILED", "E-INTAKE-ALL-FAILED")]
    # one file registered beside a failed one: the request is DONE (partial failures are items, not the request)
    rid2 = intake(iw, e)["request_id"]
    in1, cp1 = files(iw, e, b"date,amount\n2026-02-03,12.00\n", media=CSV)
    ok(progress(iw, e, rid2, [bad[0] | {"revision": "r9"},
                              {"file_id": in1["file_id"], "revision": in1["m1"]["head_revision"], "name": "b.csv"}]))
    assert ok(register(iw, e, reg_body(iw, e, in1, cp1, name="b.csv", request_id=rid2)))["outcome"] == "REGISTERED"
    res = ok(progress(iw, e, rid2, [], run_state="DONE"))
    assert res["request"] == {"state": "DONE", "files_seen": 2, "files_done": 1, "files_failed": 1}


@pytest.mark.req("SRC-007")
def test_the_privileged_intake_helpers_refuse_a_runtime_call_outside_its_verified_call(iw):
    """R1A2-REV-001: the runtime login (tfai_app) holds EXECUTE on the definer bodies of the intake tools, so each body
    checks that it runs inside a call whose credential K3 verified in this transaction, for that call's user and its
    context company. A direct call with no credential, with a context the login set itself, or with a verified call of
    one company naming another company is refused (E-CALL-CONTEXT) and leaves nothing; the tools still work. Red before
    the correction: each direct call ran for any company and user."""
    inst, a, b = iw["inst"], iw["cos"]["A"], iw["cos"]["B"]
    roots(iw, a)
    roots(iw, b)
    ua, ub = a["owner"]["id"], b["owner"]["id"]
    calls = [("SELECT public.tfai_intake_status_json(%s)", lambda c, u: [c]),
             ("SELECT public.tfai_intake_request_do(%s, %s, '{}')", lambda c, u: [c, u]),
             ("SELECT public.tfai_intake_cancel_do(%s, %s, gen_random_uuid())", lambda c, u: [c, u]),
             ("SELECT public.tfai_agent_bind_do(%s, %s, NULL)", lambda c, u: [c, u]),
             ("SELECT public.tfai_agent_unbind_do(%s, %s)", lambda c, u: [c, u]),
             ("SELECT public.tfai_drive_root_request_do(%s, %s, '{}')", lambda c, u: [c, u])]
    before = inst.sql("SELECT (SELECT count(*) FROM tfai_intake_request), (SELECT count(*) FROM tfai_audit_event), "
                      "(SELECT count(*) FROM tfai_drive_root_request)")

    def refused_direct(setup, company, user, only_user_bodies=False):
        for q, args in calls[1:] if only_user_bodies else calls:
            with psycopg.connect(inst.app_dsn()) as c:
                for s_, a_ in setup:
                    c.execute(s_, a_)
                with pytest.raises(psycopg.Error) as e:
                    c.execute(q, args(company, user))
                assert e.value.diag.message_primary == "E-CALL-CONTEXT", (q, e.value)
                c.rollback()

    ctx_b = [("SELECT set_config('app.user_id', %s, true)", [str(ub)]),
             ("SELECT set_config('app.company_id', %s, true)", [b["cid"]])]
    refused_direct([], b["cid"], ub)  # no context
    refused_direct(ctx_b, b["cid"], ub)  # a context the login set itself, no verified credential
    verified_a = [("SELECT public.tfai_api_authn(%s::jsonb)", [json.dumps(inst.cred(a["owner"]))]),
                  ("SELECT set_config('app.user_id', %s, true)", [str(ua)]),
                  ("SELECT set_config('app.company_id', %s, true)", [a["cid"]])]
    refused_direct(verified_a, b["cid"], ub)  # A's verified call naming company B and its user
    refused_direct(verified_a, b["cid"], ua)  # A's verified call naming company B
    refused_direct(verified_a, a["cid"], ub, True)  # A's verified call naming another user (the writers)
    assert inst.sql("SELECT (SELECT count(*) FROM tfai_intake_request), (SELECT count(*) FROM tfai_audit_event), "
                    "(SELECT count(*) FROM tfai_drive_root_request)") == before
    # the same verified call reads its own company; the tools work as before
    with psycopg.connect(inst.app_dsn()) as c:
        for s_, a_ in verified_a:
            c.execute(s_, a_)
        assert "request" in c.execute("SELECT public.tfai_intake_status_json(%s)", [a["cid"]]).fetchone()[0]
    assert "request" in status(iw, a)
    # nothing but definer code writes the verified call
    assert inst.sql("SELECT has_table_privilege('tfai_app', 'tfai_call_verified', 'SELECT,INSERT,UPDATE,DELETE')") \
        == [(False,)]


# ---------------------------------------------------------------- isolation
@pytest.mark.req("SRC-007")
def test_the_intake_tables_are_isolated_and_the_agent_login_reaches_only_the_signed_entries(iw):
    inst = iw["inst"]
    tables = ["tfai_agent_binding", "tfai_drive_root_request", "tfai_intake_request", "tfai_intake_item",
              "tfai_intake_receipt", "tfai_intake_report", "tfai_native_export_receipt", "tfai_native_source",
              "tfai_source_derived"]
    assert inst.sql("SELECT relname, relrowsecurity, relforcerowsecurity FROM pg_class WHERE relname = ANY(%s) "
                    "ORDER BY relname", [tables]) == [(t, True, True) for t in sorted(tables)]
    for role in ("tfai_app", "tfai_backup"):
        for t in tables:
            assert inst.sql("SELECT has_table_privilege(%s, %s, 'SELECT,INSERT,UPDATE,DELETE')", [role, t]) == [
                (False,)], (role, t)
    with psycopg.connect(bk_login(inst), autocommit=True) as c:
        for q in ("SELECT public.tfai_agent_source_register(gen_random_uuid(), '{}')",
                  "SELECT public.tfai_intake_request_do(gen_random_uuid(), 1, '{}')",
                  "SELECT count(*) FROM public.tfai_intake_request"):
            with pytest.raises(errors.InsufficientPrivilege):
                c.execute(q)
    with psycopg.connect(inst.app_dsn(), autocommit=True) as c:
        for q in ("SELECT public.tfai_agent_call('agent_roots', '{}', '{}', '{}')",
                  "SELECT public.tfai_intake_wake('{}', gen_random_uuid(), NULL)",
                  "SELECT tfai_bk.agent_intake('agent_roots', '{}', '{}', '{}')"):
            with pytest.raises(errors.InsufficientPrivilege):
                c.execute(q)
    # the user of one company does not see another company's intake through its tools
    a, b = iw["cos"]["A"], iw["cos"]["B"]
    assert inst.code(a["owner"], "intake_status", company_id=b["cid"]) in ("E-AUTH-DENIED", "E-NOT-FOUND", "E-AUTH")
