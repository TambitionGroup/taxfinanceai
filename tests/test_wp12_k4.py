"""WP-12, K4: the desk module of the Apps Script agent (agent/k4/desk.js; FU-36 to FU-39; TFAI-DEC-R1B-002).

Runs worker/test/k4_desk.test.mjs: the script, unchanged and loaded with backup.js and intake.js as one Apps Script project,
in a Node vm with stand-ins for the Apps Script services, a synthetic Drive and its Google Docs, against the real Worker and
the real K3 of an isolated synthetic instance. Then checks what the runs left in K3, the workbook as a spreadsheet program
opens it, and the script itself: what it calls and that it deletes and trashes nothing. The real-Drive run is the Owner's
step (docs/runbook/TFAI_K4_Intake_Setup.md). Synthetic data only."""
import json
import os
import re
import uuid
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

import pytest

from .b19_world import Inst
from .conftest import synth_email
from .test_b07_ledger import KEY_ONLY
from .test_wp01_settings import TAX, account, fiscal, ledger, profile
from .test_wp09a_backup import Key, bk_login, register_agent
from .test_wp09a_k4 import _functions
from .test_worker import _uri, run_node

ROOT = Path(__file__).resolve().parents[1]
K4 = ROOT / "agent" / "k4" / "desk.js"
NODE_TESTS = 33  # with the CSV and ZIP files of WP-16, the steps for a client (TFAI-DEC-R1C-001), the name and the place of a copy and the messages of two companies (NEXT step 4) and the folders that follow the name of a year (TFAI-DEC-NEXT-002) and the mailbox in Outlook (NEXT step 7)
NS = {"m": "http://schemas.openxmlformats.org/spreadsheetml/2006/main"}


def settings(inst, owner, cid):
    """Confirmed settings: the fiscal year 2025-06-01 to 2026-05-31 and one bank account, so twelve statements are expected."""
    lmap = inst.ok(owner, "mapping_create", company_id=cid, kind="LEDGER_SNAPSHOT", spec=KEY_ONLY)["mapping_id"]
    name = inst.sql("SELECT legal_name FROM tfai_company WHERE id = %s", [cid])[0][0]
    year = {"F-052": "2025-06-01", "F-053": "2026-05-31", "F-054": "REGULAR", "F-056": "OPEN"}
    content = {"profile": profile(**{"F-010": name}), "tax": dict(TAX), "fiscal": fiscal((year,), fye=(5, 31), first=2026), "ledger": ledger(lmap),
               "accounts": [{**account(str(uuid.uuid4())), "F-065": "2025-06-01"}]}
    v = inst.ok(owner, "settings_submit", company_id=cid, base_version_no=0, content=content, unresolved=[])["settings"]
    inst.ok(owner, "settings_confirm", company_id=cid, version_no=v["version_no"], content_sha256=v["content_sha256"])


@pytest.fixture(scope="module")
def k4d(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp12-k4")
    inst = Inst("k4d", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-k4d"), "--password-file", str(pw))
    key = Key(tmp / "gnupg")
    inst.manage("tfai_bk", "key-register", "--public-key", str(key.public))
    code = register_agent(inst, "k4-desk-apps-script")
    cos = {}
    for n in ("a", "b"):
        owner = inst.user(f"owner-k4d-{n}")
        inst.manage("tfai_entitlement", "--email", owner["email"], "--grant", "COMPANY_CREATE")
        cid = inst.ok(owner, "company_create", legal_name=f"CO-{n.upper()} Synthetic")["company_id"]
        assert inst.ok(owner, "agent_bind", company_id=cid)["state"] == "BOUND"
        settings(inst, owner, cid)
        cos[n] = {"cid": cid, "cred": inst.cred(owner), "web": inst.web_session(owner), "email": owner["email"]}
    out, xlsx = tmp / "summary.json", tmp / "report.xlsx"
    fixture = {"binding": inst.sql("SELECT public.tfai_op_instance_binding()")[0][0], "code": code, "backup_dsn": _uri(bk_login(inst)),
               "app_dsn": _uri(inst.app_dsn()), "super_dsn": inst.super_url(), "out": str(out), "xlsx": str(xlsx), **cos}
    yield {"inst": inst, "env": dict(os.environ, TFAI_K4D_FIXTURE=json.dumps(fixture)), "out": out, "xlsx": xlsx, **cos}
    key.close()


@pytest.mark.req("SRC-009")
@pytest.mark.req("CLS-003")
@pytest.mark.req("OPS-008")
@pytest.mark.req("OPS-014")
@pytest.mark.req("OPS-016")
def test_k4_desk_module_against_k2_and_k3(k4d):
    inst = k4d["inst"]
    res = run_node(k4d["env"], "test/k4_desk.test.mjs")
    assert "ℹ fail 0" in res and "ℹ cancelled 0" in res and f"ℹ pass {NODE_TESTS}" in res, res[-4000:]
    summary = json.loads(k4d["out"].read_text(encoding="utf-8"))
    assert summary["lines"] and summary["moves"]
    assert inst.sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'AGENT_REFUSED'") == [(0,)]
    assert inst.sql("SELECT DISTINCT state FROM tfai_output ORDER BY 1") == [("SUPERSEDED",), ("WRITTEN",)]
    # every file on record has its SHA-256, and one report has one written version
    assert inst.sql("SELECT count(*) FROM tfai_output o, jsonb_array_elements(o.files) f WHERE f ->> 'sha256' !~ '^[0-9a-f]{64}$'") == [(0,)]
    assert inst.sql("SELECT max(n) FROM (SELECT count(*) AS n FROM tfai_output WHERE state = 'WRITTEN' GROUP BY company_id, report, fiscal_year) x") == [(1,)]
    # the workbook: every part is well-formed XML, every relation leads to a part, and the counts are numbers
    with zipfile.ZipFile(k4d["xlsx"]) as z:
        names = set(z.namelist())
        parts = {n: ET.fromstring(z.read(n)) for n in names}
        targets = {"xl/" + r.get("Target") for r in parts["xl/_rels/workbook.xml.rels"]}
    assert targets <= names and "[Content_Types].xml" in names
    assert {o.get("PartName").lstrip("/") for o in parts["[Content_Types].xml"] if o.get("PartName")} <= names
    summary_sheet = parts["xl/worksheets/sheet2.xml"]
    cells = {c.get("r"): c for c in summary_sheet.iterfind(".//m:c", NS)}
    sums = [c for c in cells.values() if c.find("m:f", NS) is not None]
    assert len(sums) == 4
    for c in sums:  # the formula and the value written with it agree
        col, first, last = re.fullmatch(r"SUM\(([A-Z]+)([0-9]+):[A-Z]+([0-9]+)\)", c.find("m:f", NS).text).groups()
        assert sum(int(cells[f"{col}{n}"].find("m:v", NS).text) for n in range(int(first), int(last) + 1)) == int(c.find("m:v", NS).text)


@pytest.mark.req("SRC-007")
def test_k4_desk_deletes_nothing_and_writes_only_where_k3_ordered():
    src = K4.read_text(encoding="utf-8")
    fns = _functions(src)
    for forbidden in ("setTrashed", "Drive.Files.remove", "Drive.Files.delete", "emptyTrash", "removeFile", "removeFolder",
                      "moveTo(", "setContent", "addFile", "addFolder", "setText", "replaceText", ".clear(", "UrlFetchApp", "newTrigger",
                      "createFile", "createFolder", "console.log"):
        assert forbidden not in src, forbidden
    # the calls to K3, all through the signed call of the intake module
    assert set(re.findall(r"'(agent_[a-z_]+)'", src)) == {"agent_desk_next", "agent_desk_ack", "agent_mail"}
    # a client (Owner order of 2026-12-25): one share to read, one share taken back, one copy into 99-From-CPA, one e-mail
    assert src.count(".remove(") == 1 and "Drive.Permissions.remove(j.folder_id, p.id)" in fns["dkUnshare_"]
    assert "j.permission_id ? p.id === j.permission_id" in fns["dkUnshare_"] and "p.role === 'reader'" in fns["dkUnshare_"]  # no other share
    assert src.count("Drive.Permissions.create(") == 1 and "role: 'reader', emailAddress: j.email" in fns["dkShare_"]
    assert src.count("Drive.Files.copy(") == 1 and "j.path[0] !== TFAI_DK.FROM_CPA" in fns["dkCopy_"]
    assert src.count("MailApp.sendEmail(") == 1 and "E-MAIL-SENDER" in fns["dkMail_"] and "GmailApp" not in src
    # the mailbox is read only: four reading calls of the Gmail service and nothing else of it, in the account K3 names, by the label K3 names
    assert sorted(re.findall(r"Gmail\.([A-Za-z.]+)\(", src)) == ["Users.Labels.list", "Users.Messages.Attachments.get", "Users.Messages.get", "Users.Messages.list"]
    assert "E-MAIL-ACCOUNT" in fns["mbList_"] and "labelIds: [label.id]" in fns["mbList_"] and "on.indexOf(box.label) < 0" in fns["mbMessage_"]
    # Outlook (step 7): the server reads it; the script asks through the same signed call and holds no address of Microsoft and no permission
    assert "graph.microsoft" not in src and "microsoftonline" not in src and "sealed" not in src and set(re.findall(r"ask\('([A-Z]+)'", fns["mbOutlook_"])) == {"LOOK", "OPEN", "PART"}
    for other in ("backup.js", "intake.js"):
        assert "Gmail" not in (K4.parent / other).read_text(encoding="utf-8")
    # folders, documents and files are created only in the folder of the order; one move, from the recorded folder to the archive,
    # and one new name for a folder K3 has on record (TFAI-DEC-NEXT-002: the folders follow the name of the fiscal year)
    assert "Drive.Files.update({ name: f.name }, x.id, null, where)" in fns["dkMove_"] and "dkMeta_(f.folder_id)" in fns["dkMove_"] and "Drive.Files.create(" not in fns["dkMove_"]
    assert src.count("Drive.Files.create(") == 5 and src.count("Drive.Files.update(") == 4 and "Drive.Files.update({ name: j.name }, j.id, null, { fields: 'id,name' })" in fns["dkName_"]
    assert "parents: [f.parent_id] }, null," in fns["dkFolder_"] and "parents: [d.parent_id] }, null," in fns["dkNotes_"]
    assert "parents: [o.folder_id]," in fns["dkFile_"] and "dkPath_(job.inbox, " in fns["mbOne_"] and "parents: [folder], appProperties: { tfai_mail: id" in fns["mbOne_"]
    assert "{ addParents: a.folder_id, removeParents: a.from_id" in fns["dkArchive_"]
    # step 4: the copy of a file that a person corrected or took out goes to the folder K3 names, below the folder of the order; no new name, no new content
    assert "Drive.Files.update({}, x.id, null, { addParents: to, removeParents:" in fns["dkPlace_"] and "dkPath_(j.folder_id, p)" in fns["dkPlace_"]
    assert src.count("appendParagraph(") == 1 and src.count("saveAndClose(") == 1
    # both runs call it only when the file is in the project: a project without desk.js works as before
    for other in ("backup.js", "intake.js"):
        text = (K4.parent / other).read_text(encoding="utf-8")
        assert text.count("typeof dkStep_ === 'function'") == 1 and text.count("dkStep_(ctx)") == 1
