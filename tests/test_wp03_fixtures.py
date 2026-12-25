"""WP-03 increment G: the synthetic fixture set read end to end (TFAI-DEC-R1A-002; FSD 1.0 Part B FU-3 items 1 to 4,
FU-25 (1) to (4), FU-21; INT-015, INT-017, BNK-003, SRC-007; AT-056, AT-061 in builder form).

release/qa/qa_fixtures.py writes one synthetic statement as CSV, XLSX and PDF, Word files with and without a macro
project, ZIP archives over each container guard and e-mails with HTML, attachments, a forwarded message and a remote
image. worker/test/k4_fixtures.test.mjs puts every file into a synthetic Inbox and runs the real agent (agent/k4/intake.js)
against the real Worker and the real K3 of an isolated synthetic instance; the same files go to the Owner's QA run on
real Drive. Synthetic data only."""
import hashlib
import io
import json
import os
import re
import sys
import uuid
import zipfile
from pathlib import Path

import pytest
from pypdf import PdfReader

from .b19_world import Inst
from .conftest import synth_email
from .test_b05_banking import BANK_MAP
from .test_wp09a_backup import bk_login, register_agent
from .test_worker import _uri, run_node

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "release" / "qa"))
import qa_fixtures  # noqa: E402

NODE_TESTS = 8


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp03-fixtures")
    manifest = qa_fixtures.write(tmp / "files")
    inst = Inst("k4x", tmp).install().accept_inbox()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-k4x"), "--password-file", str(pw))
    code = register_agent(inst, "k4-fixtures-apps-script", authority=False)
    owner = inst.user("owner-k4x")
    inst.manage("tfai_entitlement", "--email", owner["email"], "--grant", "COMPANY_CREATE")
    cid = inst.ok(owner, "company_create", legal_name="CO-K4X Synthetic")["company_id"]
    assert inst.ok(owner, "agent_bind", company_id=cid)["state"] == "BOUND"
    inst.settle(owner, "profile_set", company_id=cid, fiscal_year_end="12-31", fiscal_period_start="2026-01-01",
                functional_currency="CAD")
    accounts = {k: inst.settle(owner, "account_register", company_id=cid, kind="BANK", currency="CAD",
                               institution="Synthetic Bank", display_name=f"Chequing {n}", identifier=n)["account_id"]
                for k, n in (("csv", "7201"), ("xlsx", "7202"), ("pdf", "4321"))}
    smap = inst.ok(owner, "mapping_create", company_id=cid, kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    out = tmp / "k4x-summary.json"
    fixture = {"binding": inst.sql("SELECT public.tfai_op_instance_binding()")[0][0], "code": code,
               "backup_dsn": _uri(bk_login(inst)), "app_dsn": _uri(inst.app_dsn()), "super_dsn": inst.super_url(),
               "out": str(out), "dir": str(tmp / "files"), "mapping_id": smap, "accounts": accounts,
               "cid": cid, "cred": inst.cred(owner), "web": inst.web_session(owner)}
    yield {"inst": inst, "env": dict(os.environ, TFAI_K4X_FIXTURE=json.dumps(fixture)), "out": out,
           "manifest": manifest, "dir": tmp / "files"}


@pytest.mark.req("INT-017")
def test_the_fixture_files_are_well_formed_deterministic_and_synthetic(tmp_path):
    m1 = qa_fixtures.write(tmp_path / "a")
    m2 = qa_fixtures.write(tmp_path / "b")
    assert m1 == m2 and len(m1["files"]) == 17  # the same release writes the same bytes
    d = tmp_path / "a"
    st = m1["statement"]
    # one statement, three forms: the same lines and balances in each
    csv_rows = (d / "statement.csv").read_text().splitlines()
    assert csv_rows[0] == "date,description,amount,ref" and len(csv_rows) == 1 + len(st["lines"])
    assert qa_fixtures.xlsx_rows((d / "statement.xlsx").read_bytes()) == [r.split(",") for r in csv_rows]
    text = PdfReader(d / "statement.pdf").pages[0].extract_text()
    for line in st["lines"]:
        assert line["date"] in text and line["amount"] in text and line["description"] in text
    assert f"Opening balance: {st['opening']}" in text and f"Closing balance: {st['closing']}" in text
    total = sum(int(round(float(x["amount"]) * 100)) for x in st["lines"])
    assert int(round(float(st["opening"]) * 100)) + total == int(round(float(st["closing"]) * 100))
    # the guards each archive is made for, read from its central directory as the agent reads it
    infos = {n: zipfile.ZipFile(d / n).infolist() for n in ("zip-members.zip", "zip-member-size.zip",
                                                            "zip-total-size.zip", "zip-encrypted.zip", "zip-method.zip")}
    assert len(infos["zip-members.zip"]) == 501
    assert infos["zip-member-size.zip"][0].file_size == 20 * 1024 * 1024 + 1
    assert sum(i.file_size for i in infos["zip-total-size.zip"]) > 50 * 1024 * 1024
    assert all(i.file_size <= 20 * 1024 * 1024 for i in infos["zip-total-size.zip"])
    assert infos["zip-encrypted.zip"][0].flag_bits & 1
    assert infos["zip-method.zip"][0].compress_type == zipfile.ZIP_BZIP2
    with pytest.raises(zipfile.BadZipFile):
        zipfile.ZipFile(d / "zip-broken.zip")
    # the DOCM's macro project is a marker only: no module stream, no code
    vba = zipfile.ZipFile(d / "letter.docm").read("word/vbaProject.bin")
    assert "_VBA_PROJECT".encode("utf-16-le") in vba and b"Attribute VB_" not in vba and len(vba) < 200
    assert "word/vbaProject.bin" not in zipfile.ZipFile(d / "letter.docx").namelist()
    # every address is synthetic: no real domain, and the remote image's host never resolves (RFC 2606)
    for f in m1["files"]:
        raw = (d / f["name"]).read_bytes()
        assert hashlib.sha256(raw).hexdigest() == f["sha256"]
        if f["name"].endswith(".eml"):
            hosts = {h.decode() for h in re.findall(rb"(?:@|://)([a-z0-9.-]+\.[a-z]+)", raw)}
            assert hosts <= {"synthetic.invalid", "example.invalid"}, hosts
    assert b'src="https://example.invalid/track.png"' in (d / "mail.eml").read_bytes()
    assert io.BytesIO((d / "statement.pdf").read_bytes()).read(5) == b"%PDF-"


@pytest.mark.req("INT-002")
@pytest.mark.req("INT-015")
@pytest.mark.req("INT-017")
@pytest.mark.req("BNK-003")
@pytest.mark.req("SRC-007")
@pytest.mark.req("INT-001")
@pytest.mark.req("INT-007")
@pytest.mark.req("INT-014")
@pytest.mark.req("DOC-013")
def test_the_agent_reads_every_fixture_and_one_statement_agrees_in_three_forms(fx):
    inst = fx["inst"]
    res = run_node(fx["env"], "test/k4_fixtures.test.mjs")
    assert "ℹ fail 0" in res and "ℹ cancelled 0" in res and f"ℹ pass {NODE_TESTS}" in res, res[-6000:]
    summary = json.loads(fx["out"].read_text(encoding="utf-8"))
    assert summary["statements"] == 2 and summary["derived"] >= 13
    assert {r["outcome"]: r["n"] for r in summary["containers"]} == {"EXPANDED": 7, "HOST_PATH": 3, "REFUSED": 9}
    # K3 refused no signed call: the agent refuses the archive three deep before it reads it (R1A2-REV-004), so K3's own
    # nesting bound is not reached; every container closed
    assert inst.sql("SELECT detail->>'code', detail->>'method' FROM tfai_audit_event WHERE action = 'AGENT_REFUSED'") == []
    assert inst.sql("SELECT count(*) FROM tfai_source_record s WHERE s.integrity_state = 'VERIFIED' "
                    "AND public.tfai_format_family(s.media_type) IS NOT NULL AND NOT EXISTS "
                    "(SELECT 1 FROM tfai_container c WHERE c.source_id = s.id)")[0][0] == 0


@pytest.mark.req("INT-017")
@pytest.mark.req("SRC-007")
def test_the_qa_format_check_runs_the_agents_own_work_on_the_fixtures_without_k3(tmp_path):
    """release/qa/qa_formats.js, the Owner's real-Drive check (README §6), run here with the Drive stand-ins: its
    summary is the expected result of the real run. It replaces the agent's signed call, so it reaches neither K2 nor
    K3; it never enters an installation's intake project."""
    qa_fixtures.write(tmp_path / "files")
    out = tmp_path / "qaf.json"
    env = dict(os.environ, TFAI_QAF_FIXTURE=json.dumps({"dir": str(tmp_path / "files"), "out": str(out)}))
    res = run_node(env, "test/qa_formats.test.mjs")
    assert "ℹ fail 0" in res and "ℹ cancelled 0" in res and "ℹ pass 2" in res, res[-6000:]
    summary = json.loads(out.read_text(encoding="utf-8"))
    assert summary["tfai"] == "TFAI-QA-FORMATS v1" and len(summary["files"]) == 17
    src = (ROOT / "release" / "qa" / "qa_formats.js").read_text(encoding="utf-8")
    assert "UrlFetchApp" not in src and "agent/v1" not in src  # no call of its own leaves Apps Script
    assert src.count("function inCall_(") == 1 and "QA ONLY" in src
