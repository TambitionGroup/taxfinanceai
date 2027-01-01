"""WP-03 increment E1, K3: the formats the agent reads (FSD 1.0 Part B FU-3 items 1 and 4, FU-25 (1); INT-017; Annex B
§4 "PARSER path"; NFR-020; TFAI-DEC-R1A-002).

The text of an agent CSV or TXT source (agent_parse_source), derived sources (ZIP members, e-mail parts, the CSV of a
converted spreadsheet), container bounds and outcomes (agent_container_close), the agent's work list, and the
full-bytes path for statement cells that masking changed (parse_request, parser CSV@2; CSV@3 since banking 0023, CSV@4 since banking 0031, CSV@5 since banking 0035).

One isolated synthetic instance with one registered agent and synthetic companies, as tests/test_wp02_intake.py: the
user tools are called as the runtime calls them (tfai_api_call); the agent tools are signed in Python exactly as K4
signs them and sent through the tfai_backup login. Drive observations are synthetic. Synthetic data only: the account
numbers and amounts below are invented test values."""
import base64
import hashlib
import uuid
from datetime import timedelta

import psycopg
import pytest

from operations import bk_agent_client as sig
from .b19_world import Inst
from .conftest import synth_email
from .h2 import fid, file_obs
from .test_b05_banking import BANK_MAP
from .test_wp02_intake import (CSV, PDF, T0, ag, at, company, files, intake, ok, reg_body, refused, register, roots,
                               under, versions)
from .test_wp09a_backup import binding_of, register_agent

ZIP, EML, TXT = "application/zip", "message/rfc822", "text/plain"
XLSX = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
DOCX = "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
DOCM = "application/vnd.ms-word.document.macroEnabled.12"
ACCT12 = "004587654321"  # a synthetic 12-digit account number (masking changes it)


@pytest.fixture(scope="module")
def fw(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp03-formats")
    inst = Inst("wp03f", tmp).install().accept_inbox()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-wp03f"), "--password-file", str(pw))
    code = register_agent(inst, "k4-formats", authority=False)
    at(inst, T0)
    w = {"inst": inst, "tmp": tmp, "cred": sig.parse_code(code), "binding": binding_of(inst)}
    w["cos"] = {n: company(inst, n) for n in ("A", "B", "C")}
    yield w


# ---------------------------------------------------------------- helpers
def start(w, co):
    """The company bound with its roots, and its open Inbox intake request (the agent's run reads its work)."""
    roots(w, co)
    return intake(w, co)


def source(w, co, data, media=CSV, name="bank.csv"):
    """An Inbox file of the company registered by the agent (WP-02); returns (source id, the copy observation)."""
    roots(w, co)
    inbox, copy = files(w, co, data, media=media)
    out = ok(register(w, co, reg_body(w, co, inbox, copy, name=name)))
    assert out["outcome"] == "REGISTERED", out
    return out["source_id"], copy


def parse(w, co, sid, copy, data, **extra):
    body = {"company_id": co["cid"], "source_id": sid, "copy_file_id": copy["file_id"],
            "copy_revision": copy["m1"]["head_revision"], "bytes_base64": base64.b64encode(data).decode()}
    body.update(extra)
    return ag(w, "agent_parse_source", body, company=co["cid"])


def derive(w, co, parent, method, path, data, media=CSV, receipt=None, **over):
    r = roots(w, co)
    body = {"company_id": co["cid"], "receipt_id": receipt or str(uuid.uuid4()), "parent_source_id": parent,
            "method": method, "method_version": "k4-1", "path": path, "verifier_version": "k4-intake-1",
            "release_digest": "0" * 64, "m1_at": (T0 - timedelta(minutes=1)).isoformat(),
            "m2_at": (T0 - timedelta(seconds=30)).isoformat(), "root_versions": versions(w, co),
            "file": file_obs(fid("dv"), data, under(r["PROCESSED"]), media)}
    body.update(over)
    return ag(w, "agent_derived_register", body, company=co["cid"])


def lookup(w, co, parent, method, path):
    return ok(ag(w, "agent_derived_register", {"company_id": co["cid"], "parent_source_id": parent, "method": method,
                                               "path": path}, company=co["cid"]))


def close(w, co, sid, outcome, code=None, **extra):
    body = {"company_id": co["cid"], "source_id": sid, "outcome": outcome}
    if code:
        body["code"] = code
    body.update(extra)
    return ag(w, "agent_container_close", body, company=co["cid"])


def work(w):
    return ok(ag(w, "agent_run_requests", {}))["work"]


def mine(items, sid):
    return [i for i in items if i["source_id"] == sid]


def exc(inst, subject):
    return inst.sql("SELECT code, risk, status FROM tfai_exception WHERE subject_id = %s ORDER BY raised_at, code",
                    [subject])


def src_row(inst, sid):
    return inst.sql("SELECT kind, evidence_class, processing_state, text_basis, extractor_version, "
                    "extracted_text_sha256 IS NOT NULL FROM tfai_source_record WHERE id = %s", [sid])[0]


# ---------------------------------------------------------------- the text of an agent CSV or TXT file
@pytest.mark.req("INT-002")
@pytest.mark.req("NFR-020")
def test_an_agent_csv_is_a_statement_csv_whose_checked_bytes_are_stored_masked(fw):
    inst, a = fw["inst"], fw["cos"]["A"]
    rid = start(fw, a)["request_id"]
    data = f"date,description,amount,ref\n2026-03-05,Transfer from {ACCT12},25.00,\n".encode()
    sid, copy = source(fw, a, data)
    assert src_row(inst, sid) == ("STATEMENT_CSV", "BYTE_IDENTICAL", "NEW", None, "", False)
    # the run hands the agent its work: the CSV is to be parsed, from its custody copy
    item, = mine(work(fw), sid)
    assert item["action"] == "PARSE" and item["copy_file_id"] == copy["file_id"] and item["derived"] is False
    assert item["copy_revision"] == copy["m1"]["head_revision"] and item["company_id"] == a["cid"]
    # bytes that are not the custody copy's, or another copy revision: refused, nothing changes
    assert refused(parse(fw, a, sid, copy, data + b"x")) == "E-PARSER-BYTES"
    assert refused(parse(fw, a, sid, dict(copy, m1=dict(copy["m1"], head_revision="rev-other")), data)) == \
        "E-PARSER-COPY"
    assert refused(parse(fw, a, sid, copy, b"", bytes_base64="not base64!")) == "E-PARSER-INPUT"
    assert src_row(inst, sid)[2] == "NEW"
    # the checked bytes: the text is stored masked (ORIGINAL_MASKED); the source is extracted by the agent's parser
    res = ok(parse(fw, a, sid, copy, data))
    assert res["outcome"] == "EXTRACTED" and res["source_id"] == sid, res
    assert src_row(inst, sid) == ("STATEMENT_CSV", "BYTE_IDENTICAL", "EXTRACTED", "ORIGINAL_MASKED", "k4:TEXT@1", True)
    stored, = inst.sql("SELECT t.body FROM tfai_source_text t JOIN tfai_source_record s ON s.company_id = t.company_id "
                       "AND s.extracted_text_sha256 = t.sha256 WHERE s.id = %s", [sid])[0]
    assert ACCT12 not in stored and "****4321" in stored and "2026-03-05" in stored
    line = f"2026-03-05,Transfer from {ACCT12},25.00,"
    assert inst.sql("SELECT line_digests FROM tfai_source_record WHERE id = %s", [sid])[0][0] == \
        {"2": hashlib.sha256(f"tfai-row-v1|{a['cid']}|{line}".encode()).hexdigest()}
    assert inst.sql("SELECT actor_kind, detail->>'to' FROM tfai_audit_event WHERE action = 'SOURCE_EXTRACTED' "
                    "AND subject_ref = %s", [f"source:{sid}"]) == [("SYSTEM", "EXTRACTED")]
    # done once: the work list no longer names it, and a repeat changes nothing
    assert mine(work(fw), sid) == []
    assert ok(parse(fw, a, sid, copy, data))["outcome"] == "ALREADY_EXTRACTED"
    # the text is K3's: the stored text and its basis cannot be changed afterwards
    with psycopg.connect(inst.super_url(), autocommit=True) as c, pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
        c.execute("UPDATE tfai_source_record SET extractor_version = 'other', evidence_state = 'UNSUPPORTED', "
                  "state_version = state_version + 1 WHERE id = %s", [sid])
    a["csv"] = (sid, copy, data, rid)


@pytest.mark.req("INT-017")
@pytest.mark.req("INT-006")
def test_a_file_that_is_not_utf8_text_fails_extraction_with_a_targeted_item(fw):
    inst, a = fw["inst"], fw["cos"]["A"]
    start(fw, a)
    data = b"date,amount\n2026-03-05,\xff\xfe10.00\n"
    sid, copy = source(fw, a, data, media=TXT, name="notes.txt")
    assert src_row(inst, sid)[0] == "DOCUMENT"
    assert ok(parse(fw, a, sid, copy, data)) == {"outcome": "EXTRACTION_FAILED", "source_id": sid, "reason": "ENCODING"}
    assert src_row(inst, sid)[2:4] == ("EXTRACTION_FAILED", None)
    assert exc(inst, sid) == [("UNSUPPORTED_FORMAT", "MEDIUM", "OPEN")]
    assert mine(work(fw), sid) == []
    # an empty text file the same way; a PDF is not the agent parser's (the AI host reads it)
    sid2, copy2 = source(fw, a, b"  \n", media=TXT, name="empty.txt")
    assert ok(parse(fw, a, sid2, copy2, b"  \n"))["reason"] == "EMPTY"
    sid3, copy3 = source(fw, a, b"%PDF-1.4 synthetic", media=PDF, name="invoice.pdf")
    assert mine(work(fw), sid3) == []
    assert refused(parse(fw, a, sid3, copy3, b"%PDF-1.4 synthetic")) == "E-PARSER-SOURCE"
    # another company's source is not found through this company
    b = fw["cos"]["B"]
    roots(fw, b)
    assert refused(parse(fw, b, sid, copy, data)) == "E-NOT-FOUND"


@pytest.mark.req("INT-002")
def test_a_statement_file_of_a_bank_is_read_from_its_checked_bytes_and_waits_for_its_account(fw):
    """TFAI-DEC-NEXT-007, R-268: OFX, QBO and QFX come in like a CSV; what the file says is kept, the number of the account is not."""
    inst, c = fw["inst"], fw["cos"]["C"]
    start(fw, c)
    rows = "".join(f"<STMTTRN><TRNTYPE>OTHER<DTPOSTED>202603{d}<TRNAMT>{a}<FITID>{k}<NAME>{t}</STMTTRN>" for d, a, k, t in
                   (("05", "25.00", "F1", "Synthetic café"), ("09", "-4.00", "F2", "Synthetic fee")))
    data = ("OFXHEADER:100\nDATA:OFXSGML\nVERSION:102\nCHARSET:1252\n\n<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>CAD<BANKACCTFROM><BANKID>000400"
            f"<ACCTID>{ACCT12}<ACCTTYPE>CHECKING</BANKACCTFROM><BANKTRANLIST><DTSTART>20260301<DTEND>20260331{rows}</BANKTRANLIST>"
            "<LEDGERBAL><BALAMT>121.00<DTASOF>20260331</LEDGERBAL></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>\n").encode("cp1252")
    sid, copy = source(fw, c, data, media="application/x-ofx", name="march.qbo")
    item, = mine(work(fw), sid)
    assert (item["action"], item["copy_file_id"]) == ("PARSE", copy["file_id"])
    res = ok(parse(fw, c, sid, copy, data))
    assert res["outcome"] == "EXTRACTED", res
    assert mine(work(fw), sid) == []
    f, = inst.ok(c["owner"], "line_confirm_list", company_id=c["cid"])["files"]
    assert (f["source_id"], f["state"], f["reason"], f["last4"], f["currency"], f["from"], f["to"], f["count"]) == (
        sid, "WAITING", "ACCOUNT_NONE", "4321", "CAD", "2026-03-01", "2026-03-31", 2)
    # neither the stored text nor what was read from it holds the number of the account
    stored, = inst.sql("SELECT t.body FROM tfai_source_text t JOIN tfai_source_record s ON s.company_id = t.company_id AND s.extracted_text_sha256 = t.sha256 WHERE s.id = %s", [sid])[0]
    assert ACCT12 not in stored and "Synthetic café" in stored
    assert not [r for r in inst.sql("SELECT to_jsonb(x)::text FROM tfai_statement_file x WHERE x.source_id = %s", [sid]) if ACCT12 in r[0]]
    # the account comes later: a person has the file read again, and the lines are there
    inst.settle(c["owner"], "profile_set", company_id=c["cid"], fiscal_year_end="12-31", fiscal_period_start="2026-01-01", functional_currency="CAD")
    acct = inst.settle(c["owner"], "account_register", company_id=c["cid"], kind="BANK", currency="CAD", institution="Synthetic Bank", display_name="Chequing", identifier="4321")["account_id"]
    done = inst.web_call(c["owner"], "bank_files_do", company_id=c["cid"], source_id=sid, version_no=f["version_no"], action="AGAIN")
    assert (done["ok"], done["outcome"]) == (True, "TAKEN"), done
    assert inst.sql("SELECT description, effect, amount_minor FROM tfai_txn_line WHERE account_id = %s ORDER BY line_no", [acct]) == [
        ("Synthetic café", "INCREASE", 2500), ("Synthetic fee", "DECREASE", 400)]


# ---------------------------------------------------------------- derived sources and containers
@pytest.mark.req("INT-017")
@pytest.mark.req("SRC-007")
@pytest.mark.req("INT-007")
def test_zip_members_are_derived_sources_with_their_own_receipts_and_parsed_like_originals(fw):
    inst, a = fw["inst"], fw["cos"]["A"]
    start(fw, a)
    zsid, _ = source(fw, a, b"PK\x03\x04 synthetic archive", media=ZIP, name="statements.zip")
    item, = mine(work(fw), zsid)
    assert item["action"] == "EXPAND"
    assert lookup(fw, a, zsid, "ZIP_MEMBER", "march.csv") == {"outcome": "NONE"}
    member = b"date,description,amount,ref\n2026-03-07,Synthetic fee,-2.00,\n"
    rec = str(uuid.uuid4())
    res = ok(derive(fw, a, zsid, "ZIP_MEMBER", "march.csv", member, receipt=rec))
    assert res["outcome"] == "REGISTERED" and res["evidence_class"] == "DERIVED" and res["kind"] == "STATEMENT_CSV"
    assert res["container_source_id"] == zsid and res["depth"] == 1, res
    msid = res["source_id"]
    assert inst.sql("SELECT integrity_state, evidence_class, blob_sha256, inbox_file_id = (SELECT inbox_file_id FROM "
                    "tfai_source_record WHERE id = %s), batch_id IS NOT DISTINCT FROM (SELECT batch_id FROM "
                    "tfai_source_record WHERE id = %s) FROM tfai_source_record WHERE id = %s", [zsid, zsid, msid]) == [
        ("VERIFIED", "DERIVED", hashlib.sha256(member).hexdigest(), True, True)]
    assert inst.sql("SELECT purpose, verifier_kind, inbox IS NULL FROM tfai_verification_receipt WHERE source_id = %s",
                    [msid]) == [("DERIVED", "APPS_SCRIPT", True)]
    assert inst.sql("SELECT kind, binding_no FROM tfai_custody_binding WHERE source_id = %s", [msid]) == [("DERIVED", 1)]
    assert inst.sql("SELECT method, path, depth, outcome, container_source_id::text FROM tfai_derivation "
                    "WHERE source_id = %s", [msid]) == [("ZIP_MEMBER", "march.csv", 1, "REGISTERED", zsid)]
    # the same member again (a lost answer): its registration stands; a conflicting receipt is refused
    assert ok(derive(fw, a, zsid, "ZIP_MEMBER", "march.csv", member, receipt=rec))["outcome"] == "ALREADY_REGISTERED"
    assert lookup(fw, a, zsid, "ZIP_MEMBER", "march.csv")["outcome"] == "ALREADY_REGISTERED"
    assert refused(derive(fw, a, zsid, "ZIP_MEMBER", "march.csv", member + b"x")) == "E-RECEIPT-CONFLICT"
    # the caller never names the evidence class, and the method must read the parent's format
    assert refused(derive(fw, a, zsid, "ZIP_MEMBER", "x.csv", member, evidence_class="BYTE_IDENTICAL")) == \
        "E-METHOD-NOT-CALLER"
    assert refused(derive(fw, a, zsid, "EML_TEXT", "body.txt", b"synthetic", media=TXT)) == "E-DERIVED-PARENT"
    # R1A2-REV-004: a member is not worked on while its archive is open (the archive may yet be refused whole)
    assert mine(work(fw), msid) == []
    early = {"file_id": "synthNotListed01", "m1": {"head_revision": "1"}}
    assert refused(parse(fw, a, msid, early, member)) == "E-CONTAINER-STATE"
    # a member with the bytes of a verified source of the company is not registered again: a targeted item
    sid, *_ = a["csv"]
    data = a["csv"][2]
    dup = ok(derive(fw, a, zsid, "ZIP_MEMBER", "copy-of-bank.csv", data))
    assert dup["outcome"] == "DUPLICATE" and dup["related_source_id"] == sid, dup
    assert ("DUPLICATE_SUSPECTED", "LOW", "OPEN") in exc(inst, sid)
    # the end of the expansion closes the container; nothing more is registered from it
    assert ok(close(fw, a, zsid, "EXPANDED", members=3)) == {"outcome": "CLOSED", "state": "EXPANDED", "registered": 2,
                                                             "exception_id": None}
    assert ok(close(fw, a, zsid, "EXPANDED", members=3))["outcome"] == "ALREADY_CLOSED"
    assert refused(close(fw, a, zsid, "REFUSED", "CONTAINER_LIMIT")) == "E-RECEIPT-CONFLICT"
    assert refused(derive(fw, a, zsid, "ZIP_MEMBER", "late.csv", b"date,amount\n")) == "E-CONTAINER-CLOSED"
    assert mine(work(fw), zsid) == []
    # once the archive is closed EXPANDED, the derived CSV is parsed like an original: from its own custody copy
    mitem, = mine(work(fw), msid)
    assert mitem["action"] == "PARSE" and mitem["derived"] is True and mitem["depth"] == 1
    copy = {"file_id": mitem["copy_file_id"], "m1": {"head_revision": mitem["copy_revision"]}}
    assert ok(parse(fw, a, msid, copy, member))["outcome"] == "EXTRACTED"
    assert src_row(inst, msid)[1:4] == ("DERIVED", "EXTRACTED", "ORIGINAL_MASKED")
    a["zip"] = zsid


@pytest.mark.req("INT-017")
def test_container_bounds_refuse_the_whole_container_with_a_targeted_item(fw):
    inst, a = fw["inst"], fw["cos"]["A"]
    start(fw, a)
    # nesting: a ZIP inside a ZIP is read (depth 2); a third level is refused
    top, _ = source(fw, a, b"PK\x03\x04 synthetic outer", media=ZIP, name="outer.zip")
    inner = ok(derive(fw, a, top, "ZIP_MEMBER", "inner.zip", b"PK\x03\x04 synthetic inner", media=ZIP))
    assert inner["depth"] == 1 and inner["kind"] == "DOCUMENT"
    deep = ok(derive(fw, a, inner["source_id"], "ZIP_MEMBER", "deep.zip", b"PK\x03\x04 synthetic deep", media=ZIP))
    assert deep["depth"] == 2 and deep["container_source_id"] == top
    assert refused(derive(fw, a, deep["source_id"], "ZIP_MEMBER", "x.csv", b"date,amount\n")) == "E-CONTAINER-LIMIT"
    # members and size of one container: at most 500 members and 50 MiB in all (counted over its nesting)
    with psycopg.connect(inst.super_url(), autocommit=True) as c:  # test only: a container already near its bounds
        c.execute("SET session_replication_role = replica")
        c.execute("INSERT INTO tfai_derivation (company_id, id, parent_source_id, container_source_id, method, "
                  "method_version, path, depth, outcome, source_id, related_source_id, file_id, sha256, size_bytes, "
                  "receipt_id, agent_id, recorded_at) SELECT company_id, gen_random_uuid(), %(t)s, %(t)s, 'ZIP_MEMBER', "
                  "'k4-1', 'filler-' || g, 1, 'DUPLICATE', NULL, %(t)s, 'synthFiller' || g, repeat('0', 64), "
                  "CASE WHEN g = 1 THEN 20971520 ELSE 1 END, gen_random_uuid(), %(ag)s, now() "
                  "FROM tfai_source_record, generate_series(1, 2) g WHERE id = %(t)s",
                  {"t": top, "ag": fw["cred"].agent_id})
    big = b"x" * 1024
    assert ok(derive(fw, a, top, "ZIP_MEMBER", "ok.txt", big, media=TXT))["outcome"] == "REGISTERED"
    with psycopg.connect(inst.super_url(), autocommit=True) as c:
        c.execute("SET session_replication_role = replica")
        c.execute("UPDATE tfai_derivation SET size_bytes = 20971520 WHERE container_source_id = %s AND path = 'filler-2'",
                  [top])
    assert refused(derive(fw, a, top, "ZIP_MEMBER", "over.txt", b"y" * 10485761, media=TXT)) == "E-CONTAINER-LIMIT"
    # a container K4 found over its bounds is refused as a whole: a targeted item, nothing registered from it
    z2, _ = source(fw, a, b"PK\x03\x04 synthetic bomb", media=ZIP, name="bomb.zip")
    res = ok(close(fw, a, z2, "REFUSED", "CONTAINER_LIMIT", reason="RATIO", members=0, skipped=0))
    assert res["state"] == "REFUSED" and res["exception_id"], res
    assert exc(inst, z2) == [("CONTAINER_LIMIT", "MEDIUM", "OPEN")]
    assert refused(derive(fw, a, z2, "ZIP_MEMBER", "a.csv", b"date,amount\n")) == "E-CONTAINER-LIMIT"
    # a container with registered members cannot be refused afterwards
    assert refused(close(fw, a, top, "REFUSED", "CONTAINER_LIMIT")) == "E-CONTAINER-STATE"
    # an e-mail: at most 100 parts; a malformed message is refused with its code
    e1, _ = source(fw, a, b"From: synthetic@example.invalid\r\n\r\nbody", media=EML, name="mail.eml")
    with psycopg.connect(inst.super_url(), autocommit=True) as c:
        c.execute("SET session_replication_role = replica")
        c.execute("INSERT INTO tfai_derivation (company_id, id, parent_source_id, container_source_id, method, "
                  "method_version, path, depth, outcome, source_id, related_source_id, file_id, sha256, size_bytes, "
                  "receipt_id, agent_id, recorded_at) SELECT company_id, gen_random_uuid(), %(t)s, %(t)s, 'MIME_DECODE', "
                  "'k4-1', 'part-' || g, 1, 'DUPLICATE', NULL, %(t)s, 'synthPart' || g, repeat('0', 64), 1, "
                  "gen_random_uuid(), %(ag)s, now() FROM tfai_source_record, generate_series(1, 100) g WHERE id = %(t)s",
                  {"t": e1, "ag": fw["cred"].agent_id})
    assert refused(derive(fw, a, e1, "EML_TEXT", "body.txt", b"synthetic body", media=TXT)) == "E-CONTAINER-LIMIT"
    e2, _ = source(fw, a, b"From: synthetic@example.invalid\r\nbroken", media=EML, name="broken.eml")
    assert refused(close(fw, a, e2, "REFUSED", "CONTAINER_LIMIT")) == "E-CONTAINER-INPUT"  # not an e-mail's code
    assert ok(close(fw, a, e2, "REFUSED", "MIME_MALFORMED", reason="BOUNDARY"))["state"] == "REFUSED"
    assert exc(inst, e2) == [("MIME_MALFORMED", "MEDIUM", "OPEN")]


@pytest.mark.req("INT-017")
@pytest.mark.req("DOC-013")
@pytest.mark.req("INT-001")
def test_spreadsheets_convert_to_csv_and_word_files_go_to_the_host_path_with_macros_flagged(fw):
    inst, c = fw["inst"], fw["cos"]["C"]
    start(fw, c)
    xs, _ = source(fw, c, b"PK\x03\x04 synthetic workbook", media=XLSX, name="book.xlsx")
    dc, _ = source(fw, c, b"PK\x03\x04 synthetic document", media=DOCX, name="letter.docx")
    dm, _ = source(fw, c, b"PK\x03\x04 synthetic macro document", media=DOCM, name="macro.docm")
    acts = {i["source_id"]: i["action"] for i in work(fw)}
    assert (acts[xs], acts[dc], acts[dm]) == ("CONVERT", "INSPECT", "INSPECT")
    # one sheet: Drive's conversion, written as a CSV derived from the workbook
    assert refused(derive(fw, c, xs, "DRIVE_CONVERT_CSV", "Sheet1", b"%PDF", media=PDF)) == "E-VERIFY-TYPE"
    conv = ok(derive(fw, c, xs, "DRIVE_CONVERT_CSV", "Sheet1", b"date,amount\n2026-03-09,4.00\n"))
    assert conv["kind"] == "STATEMENT_CSV" and conv["depth"] == 1
    assert ok(close(fw, c, xs, "EXPANDED", members=1))["exception_id"] is None
    # a conversion that failed: the host path, with a low item; several sheets: the host path, no item
    xs2, _ = source(fw, c, b"PK\x03\x04 synthetic workbook 2", media=XLSX, name="book2.xlsx")
    assert ok(close(fw, c, xs2, "HOST_PATH", "CONVERSION_FAILED"))["exception_id"]
    assert exc(inst, xs2) == [("CONVERSION_FAILED", "LOW", "OPEN")]
    xs3, _ = source(fw, c, b"PK\x03\x04 synthetic workbook 3", media=XLSX, name="book3.xlsx")
    assert ok(close(fw, c, xs3, "HOST_PATH", "MULTI_SHEET"))["exception_id"] is None and exc(inst, xs3) == []
    # Word files are read by the AI host as text; a macro project is never run and is flagged
    assert ok(close(fw, c, dc, "HOST_PATH", "TEXT_ONLY"))["exception_id"] is None
    assert ok(close(fw, c, dm, "HOST_PATH", "TEXT_ONLY"))["exception_id"]
    assert exc(inst, dm) == [("MACRO_PRESENT", "MEDIUM", "OPEN")]
    dc2, _ = source(fw, c, b"PK\x03\x04 synthetic document 2", media=DOCX, name="letter2.docx")
    assert ok(close(fw, c, dc2, "HOST_PATH", "TEXT_ONLY", macro_present=True))["exception_id"]
    assert exc(inst, dc2) == [("MACRO_PRESENT", "MEDIUM", "OPEN")]
    assert inst.sql("SELECT family, outcome, code, macro_present FROM tfai_container WHERE source_id = %s", [dm]) == [
        ("WORD", "HOST_PATH", "TEXT_ONLY", True)]
    assert {xs, dc, dm, xs2, xs3, dc2}.isdisjoint(i["source_id"] for i in work(fw))
    # the outcome must be one the family has
    dc3, _ = source(fw, c, b"PK\x03\x04 synthetic document 3", media=DOCX, name="letter3.docx")
    assert refused(close(fw, c, dc3, "EXPANDED")) == "E-CONTAINER-INPUT"
    assert refused(close(fw, c, a_csv(fw), "EXPANDED")) == "E-NOT-FOUND"


def a_csv(fw):
    return fw["cos"]["A"]["csv"][0]


# ---------------------------------------------------------------- the full-bytes path (Annex B §4)
@pytest.mark.req("INT-002")
@pytest.mark.req("NFR-020")
def test_a_masked_cell_is_read_once_from_the_verified_bytes_and_the_statement_imports(fw):
    inst, b = fw["inst"], fw["cos"]["B"]
    rid = start(fw, b)["request_id"]
    inst.settle(b["owner"], "profile_set", company_id=b["cid"], fiscal_year_end="12-31",
                fiscal_period_start="2026-01-01", functional_currency="CAD")
    acct = inst.settle(b["owner"], "account_register", company_id=b["cid"], kind="BANK", currency="CAD",
                       institution="Synthetic Bank", display_name="Chequing 7101", identifier="7101")["account_id"]
    ymd = inst.ok(b["owner"], "mapping_create", company_id=b["cid"], kind="STATEMENT",
                  spec=dict(BANK_MAP, date_format="%Y%m%d"))["mapping_id"]
    data = (f"date,description,amount,ref\n20260305,Transfer from {ACCT12},12345678,\n"
            "20260320,Synthetic fee,-1.50,\n").encode()
    sid, copy = source(fw, b, data)
    assert ok(parse(fw, b, sid, copy, data))["outcome"] == "EXTRACTED"
    imp = {"company_id": b["cid"], "source_id": sid, "account_id": acct, "mapping_id": ymd,
           "period_start": "2026-03-01", "period_end": "2026-03-31", "opening": "0.00", "closing": "12345676.50"}
    res = inst.call(b["owner"], "statement_import", **imp)
    assert res.get("ok") is False and "reason" in res, res
    assert (res["ok"], res["code"], res["reason"], res["row"], res["column"]) == (
        False, "E-PARSER-FORMAT", "MASKED", 2, "date")
    # the user asks for the full-bytes read; a second ask joins it; it wakes the agent through the Inbox request
    q = inst.ok(b["owner"], "parse_request", company_id=b["cid"], source_id=sid, mapping_id=ymd)
    assert q["state"] == "PENDING" and q["coalesced"] is False and q["request_id"] == rid and q["previous"] is None
    q2 = inst.ok(b["owner"], "parse_request", company_id=b["cid"], source_id=sid, mapping_id=ymd)
    assert q2["parse_request_id"] == q["parse_request_id"] and q2["coalesced"] is True
    item, = [i for i in mine(work(fw), sid) if i["action"] == "FULL_PARSE"]
    assert item["parse_request_id"] == q["parse_request_id"] and item["copy_file_id"] == copy["file_id"]
    # bytes other than the verified copy's are refused; the request waits for the right ones
    pid = q["parse_request_id"]
    assert refused(parse(fw, b, sid, copy, data + b"x", parse_request_id=pid)) == "E-PARSER-BYTES"
    # the checked bytes: only the needed cells that masking changed are kept, validated
    res = ok(parse(fw, b, sid, copy, data, parse_request_id=pid))
    assert res == {"outcome": "DONE", "parse_request_id": pid, "cells": 3}, res
    assert inst.sql("SELECT row_no, column_key, value FROM tfai_parse_cell WHERE request_id = %s "
                    "ORDER BY row_no, column_key", [pid]) == [
        (2, "amount_column", "12345678"), (2, "date_column", "20260305"), (3, "date_column", "20260320")]
    assert inst.sql("SELECT count(*) FROM tfai_parse_cell WHERE value LIKE %s", [f"%{ACCT12}%"]) == [(0,)]
    assert ok(parse(fw, b, sid, copy, data, parse_request_id=pid))["outcome"] == "ALREADY_DONE"
    assert mine(work(fw), sid) == []
    done = inst.ok(b["owner"], "parse_request", company_id=b["cid"], source_id=sid, mapping_id=ymd)
    assert (done["parse_request_id"], done["state"], done["cells"]) == (pid, "DONE", 3)
    # the import reads them (parser CSV@5); the description stays masked
    st = inst.ok(b["owner"], "statement_import", **imp)
    lines = inst.sql("SELECT posted_on::text, effect, amount_minor, description, source_row FROM tfai_txn_line "
                     "WHERE statement_id = %s ORDER BY posted_on", [st["statement_id"]])
    assert [r[:3] + r[4:] for r in lines] == [("2026-03-05", "INCREASE", 1234567800, 2), ("2026-03-20", "DECREASE", 150, 3)]
    assert ACCT12 not in lines[0][3] and "****4321" in lines[0][3]
    assert inst.sql("SELECT method_version FROM tfai_extraction_record WHERE statement_id = %s",
                    [st["statement_id"]]) == [("CSV@5",)]
    # once imported, the source is no longer a text to be read again
    assert inst.code(b["owner"], "parse_request", company_id=b["cid"], source_id=sid, mapping_id=ymd) == \
        "E-PARSE-NOT-NEEDED"


@pytest.mark.req("INT-002")
def test_a_full_bytes_read_that_does_not_validate_fails_and_is_never_used(fw):
    inst, b = fw["inst"], fw["cos"]["B"]
    start(fw, b)
    ymd = inst.ok(b["owner"], "mapping_create", company_id=b["cid"], kind="STATEMENT",
                  spec=dict(BANK_MAP, date_format="%Y%m%d"))["mapping_id"]
    data = b"date,description,amount,ref\n20261399,Synthetic,1.00,\n"
    sid, copy = source(fw, b, data)
    ok(parse(fw, b, sid, copy, data))
    pid = inst.ok(b["owner"], "parse_request", company_id=b["cid"], source_id=sid, mapping_id=ymd)["parse_request_id"]
    res = ok(parse(fw, b, sid, copy, data, parse_request_id=pid))
    assert res["outcome"] == "FAILED" and res["code"] == "E-PARSER-FORMAT" and res["detail"] == {
        "reason": "INVALID", "row": 2, "column": "date"}, res
    assert inst.sql("SELECT state, cells, error_code FROM tfai_parse_request WHERE id = %s", [pid]) == [
        ("FAILED", None, "E-PARSER-FORMAT")]
    # a new ask starts again and shows the failure before it
    again = inst.ok(b["owner"], "parse_request", company_id=b["cid"], source_id=sid, mapping_id=ymd)
    assert again["parse_request_id"] != pid and again["previous"]["parse_request_id"] == pid
    # a source the masking did not change, or not a statement CSV, needs no full-bytes read
    plain = b"date,description,amount,ref\n2026-03-05,Synthetic,1.00,\n"
    sid2, copy2 = source(fw, b, plain)
    ok(parse(fw, b, sid2, copy2, plain))
    assert inst.code(b["owner"], "parse_request", company_id=b["cid"], source_id=sid2, mapping_id=ymd) == \
        "E-PARSE-NOT-NEEDED"
    # the request is K3's: its state moves only PENDING -> DONE or FAILED, and its cells are append-only
    with psycopg.connect(inst.super_url(), autocommit=True) as c:
        with pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
            c.execute("UPDATE tfai_parse_request SET state = 'PENDING', completed_at = NULL, error_code = NULL "
                      "WHERE id = %s", [pid])
        with pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
            c.execute("DELETE FROM tfai_parse_request WHERE id = %s", [pid])


# ---------------------------------------------------------------- isolation and the catalogue
@pytest.mark.req("INT-017")
def test_the_new_tables_are_k3s_and_the_runtime_reaches_them_only_through_the_tools(fw):
    inst = fw["inst"]
    for t in ("tfai_derivation", "tfai_container", "tfai_parse_request", "tfai_parse_cell"):
        assert inst.sql("SELECT relrowsecurity AND relforcerowsecurity FROM pg_class WHERE relname = %s", [t]) == [(True,)]
        assert inst.sql("SELECT has_table_privilege('tfai_app', %s, 'SELECT')", [f"public.{t}"]) == [(False,)]
        assert inst.sql("SELECT class FROM tfai_bk.table_class WHERE tbl = %s", [t]) == [
            ("BUSINESS_HISTORY",)]
    for f in ("tfai_agent_parse_source(uuid,jsonb)", "tfai_agent_derived_register(uuid,jsonb)",
              "tfai_agent_container_close(uuid,jsonb)", "tfai_agent_work(uuid)", "tfai_format_bytes(text,text)"):
        assert inst.sql("SELECT has_function_privilege('tfai_app', %s, 'EXECUTE')", [f"public.{f}"]) == [(False,)]
    assert inst.sql("SELECT action, read_only FROM tfai_tool WHERE name = 'parse_request'") == [("IMPORT_SOURCES", False)]
    assert inst.sql("SELECT status FROM tfai_parser WHERE id = 'CSV' ORDER BY version") == [
        ("RETIRED",), ("RETIRED",), ("RETIRED",), ("RETIRED",), ("ACTIVE",)]  # CSV@5: banking 0035
    assert inst.sql("SELECT tfai_parser_current('CSV')") == [("CSV@5",)]


# ---------------------------------------------------------------- the migration itself (keep last)
@pytest.mark.req("OPS-015")
def test_the_migration_is_reversible_only_while_no_derivation_container_or_parse_request_exists(fw, tmp_path_factory):
    inst = fw["inst"]
    # the file of a bank that was read above belongs to the bookkeeping: its migration is on top and stops first
    res = inst.manage("migrate", "--database", "operator", "sources", "0012_wp03_exceptions", check=False)
    assert res.returncode != 0 and "E-TRADE-HISTORY" in res.stdout + res.stderr
    inst.sql("SET session_replication_role = replica; DELETE FROM tfai_line_number; DELETE FROM tfai_statement_file; "
             "DELETE FROM tfai_txn_line l USING tfai_statement s WHERE s.id = l.statement_id AND s.mapping_id IS NULL AND s.record_id IS NULL; "
             "DELETE FROM tfai_statement WHERE mapping_id IS NULL AND record_id IS NULL; SET session_replication_role = origin")
    res = inst.manage("migrate", "--database", "operator", "sources", "0012_wp03_exceptions", check=False)
    assert res.returncode != 0 and "E-FORMATS-HISTORY" in res.stdout + res.stderr
    assert inst.sql("SELECT schema_head FROM tfai_instance") == [(15,)]  # increment F (0014) was reversed first
    t = Inst("wp03fr", tmp_path_factory.mktemp("wp03f-reverse")).install()

    def defs():
        return t.sql("SELECT md5(string_agg(pg_get_functiondef(f::regprocedure), '|' ORDER BY f)) FROM unnest(%s::text[]) f",
                     [["public.tfai_r0_statement_import(jsonb)", "public.tfai_agent_call(text,jsonb,jsonb,text)",
                       "public.tfai_intake_args_ok(text,text)", "public.tfai_agent_source_register(uuid,jsonb)",
                       "public.tfai_source_record_transition()", "public.tfai_intake_media_ok(text)",
                       "public.tfai_source_text_basis_guard()"]])[0][0]

    def state():
        return t.sql("SELECT (SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                     "AND column_name = 'schema_head'), "
                     "(SELECT count(*) FROM pg_class WHERE relname IN ('tfai_derivation', 'tfai_container', "
                     "'tfai_parse_request', 'tfai_parse_cell')), "
                     "(SELECT count(*) FROM tfai_tool WHERE name = 'parse_request'), "
                     "(SELECT string_agg(version || status, ',' ORDER BY version) FROM tfai_parser WHERE id = 'CSV'), "
                     "(SELECT count(*) FROM pg_proc WHERE proname LIKE 'tfai\\_format\\_%%' OR proname LIKE "
                     "'tfai\\_agent\\_parse%%'), "
                     "position('DERIVED' IN (SELECT pg_get_constraintdef(oid) FROM pg_constraint "
                     "WHERE conname = 'tfai_source_evidence_class')) > 0, "
                     "(SELECT count(*) FROM tfai_evidence_ref_key WHERE key IN ('path', 'method'))")[0]

    assert state() == ("82", 4, 1, "1RETIRED,2RETIRED,3RETIRED,4RETIRED,5ACTIVE", 9, True, 2)  # increment F (0014) and WP-04 A-G on top
    patched = defs()
    res = t.manage("migrate", "--database", "operator", "sources", "0012_wp03_exceptions", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("14", 0, 0, "1ACTIVE,2RETIRED,3RETIRED,4RETIRED,5RETIRED", 0, False, 0) and defs() != patched
    res = t.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("82", 4, 1, "1RETIRED,2RETIRED,3RETIRED,4RETIRED,5ACTIVE", 9, True, 2)
    assert defs() == patched  # the reverse patches are the exact inverse of the forward ones
    assert t.sql("SELECT tfai_parser_current('CSV')") == [("CSV@5",)]
