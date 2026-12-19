"""WP-03 increment E2, K4: the agent reads the formats of the files it registered (agent/k4/intake.js, the work phase;
FSD 1.0 FU-3 items 1 and 4, FU-25 (1); INT-017; Annex B §4 "PARSER path"; TFAI-DEC-R1A-002).

Runs worker/test/k4_formats.test.mjs: the script, unchanged and loaded with backup.js as one Apps Script project, in a
Node vm with stand-ins for the Apps Script services and the Owner's synthetic Drive, against the real Worker and the
real K3 of an isolated synthetic instance (one automation agent bound to one synthetic company with a profile, a bank
account and a statement mapping whose dates are YYYYMMDD). Then checks in K3 what the runs left, and checks the script
itself: what it writes and where, and the bounds it holds. The real-Drive run is the Owner's QA step. Synthetic data
only."""
import json
import os
import re
import uuid
from pathlib import Path

import pytest

from .b19_world import Inst
from .conftest import synth_email
from .test_b05_banking import BANK_MAP
from .test_wp09a_backup import bk_login, register_agent
from .test_wp09a_k4 import _functions
from .test_worker import _uri, run_node

ROOT = Path(__file__).resolve().parents[1]
K4 = ROOT / "agent" / "k4" / "intake.js"
NODE_TESTS = 11


@pytest.fixture(scope="module")
def k4f(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp03-k4")
    inst = Inst("k4f", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-k4f"), "--password-file", str(pw))
    code = register_agent(inst, "k4-formats-apps-script", authority=False)
    owner = inst.user("owner-k4f")
    inst.manage("tfai_entitlement", "--email", owner["email"], "--grant", "COMPANY_CREATE")
    cid = inst.ok(owner, "company_create", legal_name="CO-K4F Synthetic")["company_id"]
    assert inst.ok(owner, "agent_bind", company_id=cid)["state"] == "BOUND"
    inst.settle(owner, "profile_set", company_id=cid, fiscal_year_end="12-31", fiscal_period_start="2026-01-01",
                functional_currency="CAD")
    acct = inst.settle(owner, "account_register", company_id=cid, kind="BANK", currency="CAD",
                       institution="Synthetic Bank", display_name="Chequing 7101", identifier="7101")["account_id"]
    ymd = inst.ok(owner, "mapping_create", company_id=cid, kind="STATEMENT",
                  spec=dict(BANK_MAP, date_format="%Y%m%d"))["mapping_id"]
    out = tmp / "k4f-summary.json"
    fixture = {"binding": inst.sql("SELECT public.tfai_op_instance_binding()")[0][0], "code": code,
               "backup_dsn": _uri(bk_login(inst)), "app_dsn": _uri(inst.app_dsn()), "super_dsn": inst.super_url(),
               "out": str(out), "account_id": acct, "mapping_id": ymd,
               "a": {"cid": cid, "cred": inst.cred(owner)}}
    yield {"inst": inst, "env": dict(os.environ, TFAI_K4F_FIXTURE=json.dumps(fixture)), "out": out, "cid": cid}


@pytest.mark.req("INT-002")
@pytest.mark.req("INT-017")
@pytest.mark.req("SRC-007")
@pytest.mark.req("NFR-020")
@pytest.mark.req("INT-001")
@pytest.mark.req("INT-007")
@pytest.mark.req("DOC-013")
def test_k4_reads_csv_zip_email_workbook_and_word_files_against_k2_and_k3(k4f):
    inst = k4f["inst"]
    res = run_node(k4f["env"], "test/k4_formats.test.mjs")
    assert "ℹ fail 0" in res and "ℹ cancelled 0" in res and f"ℹ pass {NODE_TESTS}" in res, res[-6000:]
    summary = json.loads(k4f["out"].read_text(encoding="utf-8"))
    assert inst.sql("SELECT count(*) FROM tfai_derivation")[0][0] == summary["derived"] > 0
    # every derived source has its own agent receipt (purpose DERIVED) and custody binding in the Processed root
    rows = inst.sql("SELECT r.purpose, r.verifier_kind, r.verifier_version, b.kind FROM tfai_source_record s "
                    "JOIN tfai_verification_receipt r ON r.id = s.decided_receipt_id "
                    "JOIN tfai_custody_binding b ON b.source_id = s.id WHERE s.evidence_class = 'DERIVED'")
    assert rows and set(rows) == {("DERIVED", "APPS_SCRIPT", "k4-intake-1", "DERIVED")}, rows
    # every container K4 worked on is closed; none half-done
    assert inst.sql("SELECT count(*) FROM tfai_source_record s WHERE s.integrity_state = 'VERIFIED' "
                    "AND public.tfai_format_family(s.media_type) IS NOT NULL AND NOT EXISTS "
                    "(SELECT 1 FROM tfai_container c WHERE c.source_id = s.id)")[0][0] == 0
    # one refused container and one failed read are the only items left; no signed call was refused
    assert inst.sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'AGENT_REFUSED'")[0][0] == 0
    assert inst.sql("SELECT state FROM tfai_parse_request") == [("DONE",)]


@pytest.mark.req("INT-017")
@pytest.mark.req("SRC-007")
def test_k4_writes_derived_files_only_into_the_processed_root_and_checks_bounds_before_it_unzips():
    src = K4.read_text(encoding="utf-8")
    fns = _functions(src)
    # Drive writes: the server-side copy (step 2), a native artifact (N3), a derived file and a converted workbook,
    # every one into the Processed root
    assert src.count("Drive.Files.copy(") == 2 and src.count("Drive.Files.create(") == 2
    for fn in ("inCopyOf_", "inNative_", "inDerived_", "inConvert_"):
        assert "parents: [job.processed]" in fns[fn], fn
    # a derived file is looked up in K3 and by its appProperties before one is written
    d = fns["inDerived_"]
    assert d.index("'agent_derived_register', base") < d.index("tfai_dpath") < d.index("Drive.Files.create(")
    # the archive's central directory is read and the bounds checked before anything is decompressed
    z = fns["inZip_"]
    assert z.index("inZipDir_(bytes)") < z.index("ZIP_MEMBERS") < z.index("Utilities.unzip(")
    # the bounds are FSD 1.0 FU-25 (1)'s
    assert re.search(r"ZIP_MEMBERS: 500,", src) and re.search(r"ZIP_BYTES: 52428800,", src)
    assert re.search(r"EML_PARTS: 100,", src) and re.search(r"EML_DEPTH: 5,", src)
    # the HTML of an e-mail is made inert before Google prints it
    e = fns["inEml_"]
    assert e.index("inSanitize_(") < e.index("getAs('application/pdf')")
    for tag in ("script", "iframe", "img", "link", "meta", "base", "form", "object", "embed"):
        assert tag in fns["inSanitize_"], tag
    # a Word file is only inspected: nothing of it is run or converted
    assert "Drive.Files" not in fns["inInspect_"] and "getAs" not in fns["inInspect_"]
