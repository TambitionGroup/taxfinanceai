"""WP-03 increment A, K3: extraction records on the host path, binding, masking, the check set, confirmation and the
usable-value predicate (FSD 1.0 Part B FU-3 items 1-5; Annex B §4; TFAI-DEC-R1A-002).

One isolated synthetic instance with two synthetic companies. Sources are proven by the Owner-run verifier against the
synthetic Drive (tests/h2.py); the AI host's reading is what a test submits. The tools are called as the runtime calls
them (tfai_api_call). Synthetic data only: the account and card numbers below are invented test values."""
import hashlib
import json
import uuid

import psycopg
import pytest

from . import coa_seed
from .b19_world import Inst
from .conftest import synth_email

ACCT12 = "004512345678"            # synthetic 12-digit bank account number
CARD16 = "4111 1111 1111 1111"     # Luhn-valid test card number
BN15 = "123456782RT0001"           # synthetic GST/HST number (declared identifier, kept in full)
STMT = "Synthetic Bank statement for account " + ACCT12


def company(inst, name):
    owner = inst.user(f"owner-{name}")
    inst.manage("tfai_entitlement", "--email", owner["email"], "--grant", "COMPANY_CREATE")
    cid = inst.ok(owner, "company_create", legal_name=f"CO-{name} Synthetic")["company_id"]
    inst.settle(owner, "profile_set", company_id=cid, fiscal_year_end="12-31", fiscal_period_start="2026-01-01",
                functional_currency="CAD")
    gen = [t for t in inst.ok(owner, "workpaper_template_list", company_id=cid)["templates"]
           if t["template_id"] == "GENERIC_DRAFT_V1"][0]
    inst.ok(owner, "workpaper_template_activate", company_id=cid, template_id="GENERIC_DRAFT_V1",
            template_sha256=gen["sha256"])
    return {"owner": owner, "cid": cid}


@pytest.fixture(scope="module")
def xw(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp03-extraction")
    inst = Inst("wp03", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-wp03"), "--password-file", str(pw))
    yield {"inst": inst, "cos": {n: company(inst, n) for n in ("A", "B")}}


# ---------------------------------------------------------------- helpers
def source(xw, co="A", data=None, name=None):
    """A verified source and its Processed copy (file id, revision, SHA-256, MD5)."""
    inst, c = xw["inst"], xw["cos"][co]
    data = data or f"%PDF-1.4 synthetic statement {uuid.uuid4().hex}".encode()
    sid = inst.register(c["owner"], c["cid"], data, name or f"stmt-{uuid.uuid4().hex[:6]}.pdf", media="application/pdf")
    cp, rev = inst.sql("SELECT copy_file_id, copy_head_revision FROM tfai_custody_binding WHERE source_id = %s "
                       "ORDER BY binding_no DESC LIMIT 1", [sid])[0]
    return {"source_id": sid, "copy_file_id": cp, "revision": rev, "sha256": hashlib.sha256(data).hexdigest(),
            "md5": hashlib.md5(data).hexdigest()}  # noqa: S324 (Drive's md5)


def val(key, value, conf=0.97, **loc):
    return {"key": key, "value": value, "locator": {"page": 1, "line": 1, **loc}, "confidence": conf}


def statement_values(closing="1150.00", line2_date="2026-03-20"):
    return [val("period_start", "2026-03-01"), val("period_end", "2026-03-31"),
            val("opening_balance", "1000.00"), val("closing_balance", closing),
            val("line.1.date", "2026-03-05", line=10), val("line.1.amount", "200.00", line=10),
            val("line.1.description", f"Transfer from {ACCT12} card {CARD16}", line=10),
            val("line.2.date", line2_date, line=11), val("line.2.amount", "-50.00", line=11),
            val("line.2.description", "Synthetic fee", line=11)]


def submit(xw, src, co="A", values=None, kind="BANK_STATEMENT", observed=True, **over):
    c = xw["cos"][co]
    body = {"company_id": c["cid"], "source_id": src["source_id"], "copy_file_id": src["copy_file_id"],
            "host": "claude", "model": "synthetic-model-1",
            "classification": {"kind": kind, "evidence": ["institution header", "statement period", "balances"]},
            "values": values if values is not None else statement_values(), "account_last4": "5678"}
    if observed:
        body["observed_sha256"] = src["sha256"]
    body.update(over)
    return xw["inst"].call(c["owner"], "extraction_submit", **body)


def ok(res):
    assert res.get("ok") is True, res
    return res


def refused(res):
    assert res.get("ok") is False, res
    return res["code"]


def by_key(rec):
    return {v["key"]: v for v in rec["values"]}


def confirm(xw, rec, keys=None, co="A", decision="CONFIRM", **extra):
    vals = [v for v in rec["values"] if keys is None or v["key"] in keys]
    c = xw["inst"].web_call(xw["cos"][co]["owner"], "extraction_confirm", company_id=xw["cos"][co]["cid"],
                        record_id=rec["record_id"],
                        decisions=[{"value_id": v["value_id"], "value_sha256": v["value_sha256"], "decision": decision,
                                    **extra} for v in vals if v["present"]])
    return c


def usable(xw, value_id):
    return xw["inst"].sql("SELECT tfai_value_usable(%s)", [value_id])[0][0]


# ---------------------------------------------------------------- host path, binding, masking, checks
@pytest.mark.req("INT-015")
@pytest.mark.req("DOC-006")
@pytest.mark.req("INT-005")
def test_a_host_reading_is_recorded_by_k3_with_its_method_binding_masking_and_checks(xw):
    inst, src = xw["inst"], source(xw)
    rec = ok(submit(xw, src))
    assert (rec["binding"], rec["binding_reason"], rec["method"], rec["method_version"]) == (
        "BOUND", None, "AI:claude", "synthetic-model-1")
    assert rec["copy_revision"] == src["revision"] and rec["processor"].startswith("host:")
    assert rec["kind"] == "BANK_STATEMENT" and rec["classification"]["hints"]["role"] == "HINT_ONLY"
    assert rec["validation"]["check_set"] == "TFAI-CHK-2" and rec["validation"]["failed"] == []
    assert set(rec["validation"]["passed"]) == {"FORMAT", "REQUIRED", "TOTALS", "PERIOD"}
    v = by_key(rec)
    # NFR-020: a run of 8 or more digits becomes **** and its last four; the original stays readable in Drive
    assert v["line.1.description"]["value"] == "Transfer from ****5678 card ****1111"
    dumped = json.dumps(rec)  # ids and hashes are hex, so the check looks for the numbers as written
    assert ACCT12 not in dumped and CARD16 not in dumped and CARD16.replace(" ", "") not in dumped
    # all checks passed: VALIDATED, but a host-read value is usable only once the user confirmed it (OD-043)
    assert {x["state"] for x in rec["values"]} == {"VALIDATED"} and not any(x["usable"] for x in rec["values"])
    assert rec["review"] == "NEEDS_CONFIRMATION"
    # nothing of the full numbers reached any table of the record or the audit trail
    dump = inst.sql("SELECT (SELECT json_agg(r)::text FROM tfai_extraction_record r) || "
                    "(SELECT json_agg(v)::text FROM tfai_extracted_value v) || "
                    "(SELECT json_agg(a)::text FROM tfai_audit_event a)")[0][0]
    assert ACCT12 not in dump and CARD16 not in dump and CARD16.replace(" ", "") not in dump


@pytest.mark.req("INT-015")
def test_a_caller_never_names_the_method_the_binding_or_a_state(xw):
    src = source(xw)
    for extra in ({"method": "PARSER"}, {"method_version": "CSV@1"}, {"binding": "BOUND"}, {"state": "VALIDATED"},
                  {"validation": {}}, {"processor": "parser:x"}):
        assert refused(submit(xw, src, **extra)) == "E-METHOD-NOT-CALLER", extra
    for extra in ({"state": "VALIDATED"}, {"validated": True}, {"confirmed": True}, {"method": "PARSER"}):
        values = statement_values()
        values[0] = {**values[0], **extra}
        assert refused(submit(xw, src, values=values)) == "E-METHOD-NOT-CALLER", extra
    # DOC-006: no record without the reader's method and version
    assert refused(submit(xw, src, host=None)) == "E-INPUT-METHOD"
    assert refused(submit(xw, src, model=None)) == "E-INPUT-METHOD"
    assert refused(submit(xw, src, reader="PARSER")) == "E-INPUT-METHOD"
    rec = ok(submit(xw, src, reader="OCR"))
    assert (rec["method"], rec["method_version"]) == ("OCR", "claude:synthetic-model-1")
    assert xw["inst"].sql("SELECT count(*) FROM tfai_extraction_record WHERE source_id = %s",
                          [src["source_id"]]) == [(1,)]


@pytest.mark.req("INT-015")
def test_k3_decides_the_binding_from_the_receipt_of_the_processed_copy(xw):
    src = source(xw)
    cases = [({"observed_sha256": src["sha256"], "observed_md5": "0" * 32}, ("BOUND", None)),  # MD5 never overrides
             ({"observed_sha256": "1" * 64}, ("UNBOUND", "CONFLICT")),
             ({"observed_revision": src["revision"]}, ("BOUND", None)),
             ({"observed_revision": src["revision"], "observed_md5": src["md5"]}, ("BOUND", None)),
             ({"observed_revision": src["revision"], "observed_md5": "0" * 32}, ("UNBOUND", "CONFLICT")),
             ({"observed_revision": "rev-other"}, ("UNBOUND", "CONFLICT")),
             ({"observed_md5": "0" * 32}, ("UNBOUND", "CONFLICT")),
             ({}, ("UNBOUND", "UNKNOWN"))]
    for obs, want in cases:
        rec = ok(submit(xw, src, observed=False, **obs))
        assert (rec["binding"], rec["binding_reason"]) == want, obs
    # another file than the source's Processed copy, or no copy named: refused, nothing recorded
    n = xw["inst"].sql("SELECT count(*) FROM tfai_extraction_record")[0][0]
    assert refused(submit(xw, src, copy_file_id="SYNotherCopy0001")) == "E-EXTRACT-COPY"
    assert refused(submit(xw, src, copy_file_id=None)) == "E-EXTRACT-COPY"
    assert refused(submit(xw, src, observed_sha256="not-a-hash")) == "E-INPUT-OBSERVED"
    assert xw["inst"].sql("SELECT count(*) FROM tfai_extraction_record")[0][0] == n


@pytest.mark.req("INT-015")
@pytest.mark.req("INT-014")
def test_a_failed_check_leaves_the_values_extracted_with_the_check_named(xw):
    src = source(xw)
    rec = ok(submit(xw, src, values=statement_values(closing="1149.99", line2_date="2026-04-02")))
    failed = {f["check"]: f["keys"] for f in rec["validation"]["failed"]}
    assert set(failed) == {"TOTALS", "PERIOD"} and failed["PERIOD"] == ["line.2.date"]
    v = by_key(rec)
    assert {x["state"] for x in rec["values"]} == {"EXTRACTED"}
    assert v["closing_balance"]["validation"]["failed"] == ["TOTALS"]
    assert v["line.2.date"]["validation"]["failed"] == ["PERIOD"] and v["line.1.description"]["validation"]["failed"] == []
    # FU-25 item 5 (increment B): a statement read on the host path that fails TOTALS or PERIOD raises BALANCE_MISMATCH
    # on its source, and confirming its values does not clear it
    exc = xw["inst"].sql("SELECT code, risk, status, evidence_refs->>'check' FROM tfai_exception "
                         "WHERE subject_id = %s AND evidence_refs->>'record_id' = %s ORDER BY 4",
                         [src["source_id"], rec["record_id"]])
    assert exc == [("BALANCE_MISMATCH", "HIGH", "OPEN", "PERIOD"), ("BALANCE_MISMATCH", "HIGH", "OPEN", "TOTALS")]
    ok(confirm(xw, rec))
    assert xw["inst"].sql("SELECT count(*) FROM tfai_exception WHERE evidence_refs->>'record_id' = %s "
                          "AND status = 'OPEN'", [rec["record_id"]]) == [(2,)]
    # each further reading below is of another source: a second reading of the same source with other values is a
    # fact conflict (FU-5, WP-04 increment B), not a new record
    # FORMAT: an amount that is not an amount, a date that is not a date
    rec = ok(submit(xw, source(xw), values=[val("opening_balance", "1,000"), val("period_start", "2026-02-30"),
                                     val("closing_balance", "10.00"), val("period_end", "2026-03-31")]))
    assert {f["check"]: f["keys"] for f in rec["validation"]["failed"]}["FORMAT"] == ["opening_balance", "period_start"]
    # a statement without its balances and period
    rec = ok(submit(xw, source(xw), values=[val("line.1.amount", "5.00")]))
    assert {f["check"]: sorted(f["keys"]) for f in rec["validation"]["failed"]} == {
        "REQUIRED": ["closing_balance", "opening_balance", "period_end", "period_start"]}
    # an invoice: subtotal + tax = total within 0.01
    inv = [val("subtotal", "100.00"), val("tax_amount", "13.00"), val("total", "113.01")]
    assert ok(submit(xw, source(xw), kind="INVOICE", values=inv))["validation"]["failed"] == []
    inv[2] = val("total", "113.02")
    assert ok(submit(xw, source(xw), kind="INVOICE", values=inv))["validation"]["failed"][0]["check"] == "TOTALS"


@pytest.mark.req("INT-003")
@pytest.mark.req("NFR-020")
def test_declared_identifier_fields_are_kept_in_full_and_checked(xw):
    src = source(xw, name="invoice-0001.pdf")
    values = [val("supplier_gst_hst_number", BN15), val("document_number", "INV-2026/001"),
              val("counterparty", "Synthetic Supplier Inc 123456789"), val("total", "113.00"),
              val("supplier", "1000123456 Ontario Inc. account 12345678"),
              {"key": "payment_status", "absent": True}]
    rec = ok(submit(xw, src, kind="INVOICE", values=values))
    v = by_key(rec)
    assert (v["supplier_gst_hst_number"]["value"], v["supplier_gst_hst_number"]["field_rule"]) == (BN15, "F-076")
    assert v["document_number"]["value"] == "INV-2026/001" and v["document_number"]["field_rule"] == "F-074"
    # a bare 9-digit run in free text is masked even when it is a business number
    assert v["counterparty"]["value"] == "Synthetic Supplier Inc ****6789"
    # the number in the name of a numbered company is its name (go-live 1)
    assert v["supplier"]["value"] == "1000123456 Ontario Inc. account ****5678"
    # INT-003: an absent field is NOT_PRESENT, never guessed
    assert (v["payment_status"]["status"], v["payment_status"]["value"], v["payment_status"]["state"]) == (
        "NOT_PRESENT", None, "EXTRACTED")
    # a value that fails its declared format is refused with its rule, not moved into a text column
    c = xw["cos"]["A"]
    res = submit(xw, src, kind="INVOICE", values=[val("supplier_gst_hst_number", "123456782RT001")])
    assert refused(res) == "E-FIELD-RULE"
    assert xw["inst"].sql("SELECT detail->>'code' FROM tfai_audit_event WHERE action LIKE 'DENY%%' "
                          "ORDER BY id DESC LIMIT 1")[0][0] in (None, "E-FIELD-RULE")
    # F-074 is a declared field only for an invoice, bill or receipt
    assert refused(submit(xw, src, kind="BANK_STATEMENT", values=[val("document_number", "INV-1")])) == "E-FIELD-RULE"
    assert refused(submit(xw, src, kind="INVOICE", values=[val("business_number", "12345678")])) == "E-FIELD-RULE"
    assert c  # the company of the refusals


@pytest.mark.req("INT-004")
def test_classification_needs_content_evidence_and_unclassified_content_raises_an_exception(xw):
    src = source(xw, name="receipt_march.pdf")
    assert refused(submit(xw, src, classification={"kind": "BANK_STATEMENT"})) == "E-INPUT-CLASSIFICATION"
    assert refused(submit(xw, src, classification={"kind": "PAYSTUB", "evidence": ["x"]})) == "E-INPUT-CLASSIFICATION"
    rec = ok(submit(xw, src))
    assert rec["classification"]["hints"]["file_name"] == "receipt_march.pdf"  # a hint only, the kind is the content's
    src = source(xw, name="receipt_april.pdf")  # another source: a second reading of the first one would conflict
    rec = ok(submit(xw, src, classification={"kind": "UNCLASSIFIED"}, values=[{"key": "document_type", "absent": True}]))
    assert rec["kind"] == "UNCLASSIFIED" and rec["exception_id"]
    assert xw["inst"].sql("SELECT code, subject_type, subject_id::text, evidence_refs->>'record_id' FROM tfai_exception "
                          "WHERE id = %s", [rec["exception_id"]]) == [
        ("EXTRACTION_UNCLASSIFIED", "SOURCE", src["source_id"], rec["record_id"])]


@pytest.mark.req("INT-015")
def test_values_need_a_valid_locator_and_a_confidence_or_its_reason(xw):
    src = source(xw)
    for loc in ({}, {"line": 3}, {"page": 0}, {"page": 1, "region": {"x": 0.5, "y": 0.1, "w": 0.6, "h": 0.1}},
                {"sheet": ""}, {"cell": "B2"}, {"sheet": "S1", "cell": "b2"}, {"row": 2, "colour": "x"}, {"page": 1, "region": {"x": 0.1}}):
        assert refused(submit(xw, src, values=[{"key": "total", "value": "1.00", "locator": loc,
                                                 "confidence": 0.9}])) == "E-INPUT-LOCATOR", loc
    good = [{"key": "a", "value": "x", "locator": {"page": 2, "region": {"x": 0.1, "y": 0.2, "w": 0.3, "h": 0.05}},
             "confidence": 0.5},
            {"key": "b", "value": "y", "locator": {"sheet": "Account 12345678 ", "cell": "C7"},
             "confidence_reason": "host gives no confidence"},
            {"key": "c", "value": "z", "locator": {"row": 4, "column": "amount", "member": "z/a.csv"}, "confidence": 1}]
    v = by_key(ok(submit(xw, src, kind="OTHER", values=good)))
    assert v["a"]["locator"]["region"] == {"x": 0.1, "y": 0.2, "w": 0.3, "h": 0.05}
    assert v["b"]["locator"]["sheet"] == "Account ****5678 " and v["b"]["confidence"] is None
    assert v["b"]["confidence_reason"] == "host gives no confidence"
    assert refused(submit(xw, src, values=[{"key": "a", "value": "x", "locator": {"page": 1}}])) == "E-INPUT-CONFIDENCE"
    assert refused(submit(xw, src, values=[{"key": "a", "value": "x", "locator": {"page": 1}, "confidence": 1.5}])) \
        == "E-INPUT-CONFIDENCE"
    assert refused(submit(xw, src, values=[val("a", "x"), val("a", "y")])) == "E-INPUT-VALUES"
    assert refused(submit(xw, src, values=[])) == "E-INPUT-VALUES"
    assert refused(submit(xw, src, values=[{**val("a", "x"), "extra": 1}])) == "E-INPUT-VALUES"


# ---------------------------------------------------------------- confirmation and the usable predicate
@pytest.mark.req("INT-015")
def test_a_value_on_a_later_page_is_confirmed_only_after_the_user_went_to_that_page(xw):
    """R1A2-REV-010: the Confirmation view's document frame opens at page one and its page outline is a locator only, so
    a value read on page two or later is confirmed only with the user's statement that they compared it on that page
    (page_seen equal to the value's page); a page-one value and any rejection need no page. Under the earlier K3 every
    confirmation below that names no page, or the wrong one, was accepted."""
    two = {"page": 2, "line": 4, "region": {"x": 0.1, "y": 0.2, "w": 0.3, "h": 0.05}}
    rec = ok(submit(xw, source(xw), kind="OTHER", values=[
        {"key": "p2total", "value": "75.00", "locator": two, "confidence": 0.9},
        {"key": "p2date", "value": "2026-03-31", "locator": {"page": 2, "line": 1}, "confidence": 0.9},
        val("p1total", "10.00")]))
    for extra in ({}, {"page_seen": 1}, {"page_seen": "2"}, {"page_seen": 3}, {"page_seen": True}):
        res = confirm(xw, rec, ["p2total"], **extra)
        assert refused(res) == "E-PAGE-NOT-SEEN", extra
        assert res.get("detail", {}).get("param", 2) == 2, res
    # a decision list is all or nothing: one page-two value without its page refuses the page-one value with it
    assert refused(confirm(xw, rec, ["p2total", "p1total"])) == "E-PAGE-NOT-SEEN"
    now = ok(xw["inst"].call(xw["cos"]["A"]["owner"], "extraction_get", company_id=xw["cos"]["A"]["cid"],
                             record_id=rec["record_id"]))["records"][0]
    assert {k: v["state"] for k, v in by_key(now).items()} == {
        "p2total": "VALIDATED", "p2date": "VALIDATED", "p1total": "VALIDATED"}
    w = by_key(ok(confirm(xw, rec, ["p2total"], page_seen=2)))
    assert (w["p2total"]["state"], w["p2total"]["usable"]) == ("CONFIRMED", True)
    assert by_key(ok(confirm(xw, rec, ["p1total"])))["p1total"]["state"] == "CONFIRMED"
    assert by_key(ok(confirm(xw, rec, ["p2date"], decision="REJECT", reason="Synthetic: not on page two")))[
        "p2date"]["state"] == "REJECTED"


@pytest.mark.req("INT-015")
def test_confirmation_is_bound_to_the_value_hash_and_makes_the_value_usable(xw):
    rec = ok(submit(xw, source(xw)))
    v = by_key(rec)
    c = xw["cos"]["A"]
    # a decision on a hash the user did not see is refused, nothing changes
    bad = xw["inst"].web_call(c["owner"], "extraction_confirm", company_id=c["cid"], record_id=rec["record_id"],
                          decisions=[{"value_id": v["closing_balance"]["value_id"], "value_sha256": "0" * 64,
                                      "decision": "CONFIRM"}])
    assert refused(bad) == "E-VALUE-CHANGED"
    assert refused(confirm(xw, rec, ["closing_balance"], decision="REJECT")) == "E-INPUT-REASON"
    out = ok(confirm(xw, rec, ["closing_balance", "opening_balance"]))
    w = by_key(out)
    assert (w["closing_balance"]["state"], w["closing_balance"]["usable"]) == ("CONFIRMED", True)
    assert usable(xw, w["closing_balance"]["value_id"]) is True
    out = ok(confirm(xw, out, ["line.2.description"], decision="REJECT", reason="Not on the statement"))
    w = by_key(out)
    assert (w["line.2.description"]["state"], w["line.2.description"]["usable"]) == ("REJECTED", False)
    # a decision is taken once
    assert refused(confirm(xw, out, ["closing_balance"])) == "E-STATE-TRANSITION"
    assert refused(confirm(xw, out, ["line.2.description"])) == "E-STATE-TRANSITION"
    # another company's record is not found
    b = xw["cos"]["B"]
    assert refused(xw["inst"].web_call(b["owner"], "extraction_confirm", company_id=b["cid"], record_id=rec["record_id"],
                                   decisions=[{"value_id": w["period_end"]["value_id"],
                                               "value_sha256": w["period_end"]["value_sha256"],
                                               "decision": "CONFIRM"}])) == "E-NOT-FOUND"
    assert refused(xw["inst"].call(b["owner"], "extraction_get", company_id=b["cid"],
                                   record_id=rec["record_id"])) == "E-NOT-FOUND"


@pytest.mark.req("INT-015")
def test_an_ai_host_cannot_confirm_a_value_only_the_users_act_in_the_web_view_does(xw):
    """R1A2-REV-002: the AI host can read every value hash from extraction_get, but holding the hash is not the
    user's confirmation. extraction_confirm from any channel other than the user's web session (the MCP channel, or a
    runtime call without the web entry) is refused (E-USER-ACTION-REQUIRED) and changes nothing; the same record and
    hash confirmed by the user in the web view is CONFIRMED. Red before the correction: the AI call confirmed it."""
    inst, c = xw["inst"], xw["cos"]["A"]
    src = source(xw)
    rec = ok(submit(xw, src))
    v = by_key(rec)["closing_balance"]
    dec = [{"value_id": v["value_id"], "value_sha256": v["value_sha256"], "decision": "CONFIRM"}]
    assert refused(inst.call(c["owner"], "extraction_confirm", company_id=c["cid"], record_id=rec["record_id"],
                             decisions=dec)) == "E-USER-ACTION-REQUIRED"
    [got] = ok(inst.call(c["owner"], "extraction_get", company_id=c["cid"], source_id=src["source_id"]))["records"]
    assert by_key(got)["closing_balance"]["state"] == v["state"] != "CONFIRMED"
    assert usable(xw, v["value_id"]) is False
    out = by_key(ok(inst.web_call(c["owner"], "extraction_confirm", company_id=c["cid"], record_id=rec["record_id"],
                                  decisions=dec)))
    assert (out["closing_balance"]["state"], out["closing_balance"]["usable"]) == ("CONFIRMED", True)


@pytest.mark.req("INT-015")
def test_a_correction_supersedes_the_record_and_its_values_are_never_usable_again(xw):
    src = source(xw)
    rec = ok(submit(xw, src))
    first = by_key(ok(confirm(xw, rec, ["closing_balance"])))
    rej = by_key(ok(confirm(xw, rec, ["period_end"], decision="REJECT", reason="misread")))
    new = ok(submit(xw, src, supersedes_record_id=rec["record_id"]))
    assert new["supersedes_record_id"] == rec["record_id"]
    old = ok(xw["inst"].call(xw["cos"]["A"]["owner"], "extraction_get", company_id=xw["cos"]["A"]["cid"],
                             source_id=src["source_id"]))["records"]
    assert [r["record_id"] for r in old] == [new["record_id"], rec["record_id"]]
    o = by_key(old[1])
    assert old[1]["state"] == "SUPERSEDED" and old[1]["review"] == "SUPERSEDED"
    assert o["closing_balance"]["state"] == "SUPERSEDED" and o["period_end"]["state"] == "REJECTED"
    assert not usable(xw, first["closing_balance"]["value_id"]) and not usable(xw, rej["period_end"]["value_id"])
    # a superseded record takes no decision and no second successor
    assert refused(confirm(xw, old[1], ["opening_balance"])) == "E-EXTRACT-SUPERSEDED"
    assert refused(submit(xw, src, supersedes_record_id=rec["record_id"])) == "E-EXTRACT-SUPERSEDED"


@pytest.mark.req("INT-015")
def test_values_are_immutable_and_a_tampered_value_is_void(xw):
    inst = xw["inst"]
    rec = by_key(ok(confirm(xw, ok(submit(xw, source(xw))), ["closing_balance"])))
    vid = rec["closing_balance"]["value_id"]
    with pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
        inst.sql("UPDATE tfai_extracted_value SET value = '9999.00', value_sha256 = encode(sha256('9999.00'), 'hex') "
                 "WHERE id = %s", [vid])
    with pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
        inst.sql("UPDATE tfai_extraction_record SET binding = 'BOUND', method = 'PARSER' WHERE id = %s",
                 [rec["closing_balance"]["value_id"] and inst.sql("SELECT record_id FROM tfai_extracted_value WHERE id = %s",
                                                                  [vid])[0][0]])
    with pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
        inst.sql("DELETE FROM tfai_extracted_value WHERE id = %s", [vid])
    with pytest.raises(psycopg.Error, match="E-STATE-TRANSITION"):
        inst.sql("UPDATE tfai_extracted_value SET state = 'EXTRACTED', confirmed_at = NULL, confirmed_by_id = NULL, "
                 "confirmed_sha256 = NULL, confirmed_record_sha256 = NULL WHERE id = %s", [vid])
    # a value altered behind every guard (triggers off) no longer matches its confirmation: void
    assert usable(xw, vid)
    with psycopg.connect(inst.super_url(), autocommit=True) as c:
        c.execute("SET session_replication_role = replica")
        c.execute("UPDATE tfai_extracted_value SET value = '9999.00', value_sha256 = encode(sha256('9999.00'), 'hex') "
                  "WHERE id = %s", [vid])
    assert not usable(xw, vid)
    # a VALIDATED host-path value is never usable without confirmation, and an inserted VALIDATED value needs its hash
    host = ok(submit(xw, source(xw)))
    assert all(v["state"] == "VALIDATED" and not usable(xw, v["value_id"]) for v in host["values"])
    # the runtime has no grant on either table
    c = xw["cos"]["A"]
    with psycopg.connect(inst.app_dsn(), autocommit=True) as conn:
        for t in ("tfai_extraction_record", "tfai_extracted_value"):
            with pytest.raises(psycopg.errors.InsufficientPrivilege):
                conn.execute(f"SELECT count(*) FROM {t}")
    assert c


@pytest.mark.req("INT-015")
def test_a_workpaper_or_proposal_line_cites_only_a_usable_value_of_its_company(xw):
    inst, c = xw["inst"], xw["cos"]["A"]
    rec = ok(submit(xw, source(xw)))
    v = by_key(rec)
    wp = inst.ok(c["owner"], "workpaper_create", company_id=c["cid"], template_id="GENERIC_DRAFT_V1",
                 title="Synthetic 2026 bank", period_start="2026-01-01", period_end="2026-12-31")["workpaper_id"]

    def line(value_id, cid=c["cid"], who=c["owner"]):
        return inst.call(who, "workpaper_line_add", company_id=cid, workpaper_id=wp, category="Bank",
                         description="Closing balance", amount="1150.00", currency="CAD",
                         source_type="EXTRACTED_VALUE", source_id=value_id)

    n = inst.sql("SELECT count(*) FROM tfai_workpaper_line")[0][0]
    assert refused(line(v["closing_balance"]["value_id"])) == "E-VALUE-UNCONFIRMED"
    assert inst.sql("SELECT count(*) FROM tfai_workpaper_line")[0][0] == n  # nothing created
    w = by_key(ok(confirm(xw, rec, ["closing_balance", "line.1.amount"])))
    assert ok(line(w["closing_balance"]["value_id"]))
    # another company's value is not found from company B
    b = xw["cos"]["B"]
    wpb = inst.ok(b["owner"], "workpaper_create", company_id=b["cid"], template_id="GENERIC_DRAFT_V1",
                  title="Synthetic B", period_start="2026-01-01", period_end="2026-12-31")["workpaper_id"]
    assert refused(inst.call(b["owner"], "workpaper_line_add", company_id=b["cid"], workpaper_id=wpb, category="Bank",
                             description="x", amount="1.00", currency="CAD", source_type="EXTRACTED_VALUE",
                             source_id=w["closing_balance"]["value_id"])) == "E-NOT-FOUND"
    # a direct insert that bypasses the tool (and the R0 source check, which needs the caller's context) meets the
    # value trigger all the same; the transaction is rolled back
    with psycopg.connect(inst.super_url()) as conn:
        conn.execute("ALTER TABLE tfai_workpaper_line DISABLE TRIGGER tfai_workpaper_line_guard")
        with pytest.raises(psycopg.Error, match="E-VALUE-UNCONFIRMED"):
            conn.execute("INSERT INTO tfai_workpaper_line (company_id, workpaper_id, line_no, category, description, "
                         "amount_minor, currency, source_type, source_id, created_by) SELECT company_id, id, 99, 'Bank', "
                         "'x', 1, 'CAD', 'EXTRACTED_VALUE', %s, created_by FROM tfai_workpaper WHERE id = %s",
                         [v["period_end"]["value_id"], wp])
        conn.rollback()
    assert inst.sql("SELECT tgenabled FROM pg_trigger WHERE tgname = 'tfai_workpaper_line_guard'") == [("O",)]
    # a proposal line resting on a value: unconfirmed refused, confirmed accepted
    lines = [{"account": "Bank", "side": "DEBIT", "amount": "200.00", "currency": "CAD"},
             {"account": "Revenue", "side": "CREDIT", "amount": "200.00", "currency": "CAD"}]
    content = {"entry_date": "2026-03-05", "memo": "Synthetic", "lines": [
        {**lines[0], "value_id": v["line.2.amount"]["value_id"]}, lines[1]]}
    assert refused(inst.call(c["owner"], "proposal_create", company_id=c["cid"], kind="NO_POSTING",
                             content=content)) == "E-VALUE-UNCONFIRMED"
    content["lines"][0]["value_id"] = w["line.1.amount"]["value_id"]
    pid = inst.ok(c["owner"], "proposal_create", company_id=c["cid"], kind="NO_POSTING", content=content)["proposal_id"]
    assert inst.sql("SELECT content->'lines'->0->>'value_id' FROM tfai_proposal_version WHERE proposal_id = %s",
                    [pid]) == [(w["line.1.amount"]["value_id"],)]


@pytest.mark.req("INT-015")
def test_extraction_needs_a_verified_source_of_the_company(xw):
    inst, a, b = xw["inst"], xw["cos"]["A"], xw["cos"]["B"]
    src = source(xw)
    assert refused(submit(xw, src, co="B")) == "E-NOT-FOUND"
    assert refused(submit(xw, {**src, "source_id": str(uuid.uuid4())})) == "E-NOT-FOUND"
    with psycopg.connect(inst.super_url(), autocommit=True) as c:
        c.execute("SET session_replication_role = replica")
        c.execute("UPDATE tfai_source_record SET integrity_state = 'REJECTED', integrity_reason = 'SYNTHETIC_TEST' WHERE id = %s", [src["source_id"]])
    assert refused(submit(xw, src)) == "E-SOURCE-STATE"
    assert refused(inst.call(b["owner"], "extraction_get", company_id=b["cid"], source_id=src["source_id"])) \
        == "E-NOT-FOUND"
    assert ok(inst.call(a["owner"], "extraction_get", company_id=a["cid"], source_id=src["source_id"]))["records"] == []


# ---------------------------------------------------------------- R1A2-REV-001: the verified call
# SECURITY DEFINER functions the runtime login may execute without tfai_call_guard: the call steps themselves, context
# readers and predicates, and the R0 and WP-09a bodies outside this review (listed so that a new one fails this test);
# tfai_payroll_input (WP-14) reads no table: it refuses a call text that holds a social insurance number
UNGUARDED = {
    "tfai_payroll_input",
    "tfai_export_rows",  # the full export: takes the company from the session, not from the caller
    "tfai_api_authn", "tfai_api_signin", "tfai_api_tools_bound", "tfai_backup_status_json", "tfai_binding_ok",
    "tfai_bound_write_open", "tfai_call_entry_app", "tfai_call_entry_check", "tfai_call_entry_mcp",
    "tfai_call_entry_take", "tfai_call_signin_at", "tfai_company_frozen", "tfai_company_is_drill",
    "tfai_company_write_block", "tfai_compliance_require", "tfai_compliance_status", "tfai_contract_digest",
    "tfai_create_company", "tfai_ctx_company_id", "tfai_ctx_role", "tfai_ctx_user_id", "tfai_custody_window",
    "tfai_dcr_reserve", "tfai_export_secret_found", "tfai_gate_compliance", "tfai_gate_data_class", "tfai_health",
    "tfai_instance_release_if_done", "tfai_is_active_member", "tfai_lock_company_for_membership",
    "tfai_lock_company_for_write", "tfai_registry_read_lock", "tfai_reset_cancel_do", "tfai_reset_confirm_do",
    "tfai_reset_json", "tfai_reset_open", "tfai_reset_preview_make", "tfai_reset_status_json", "tfai_restore_sources",
    "tfai_root_versions_current", "tfai_runtime_write_open", "tfai_validity_invalidate", "tfai_web_login_begin",
    "tfai_web_login_take", "tfai_web_session_close", "tfai_web_session_get", "tfai_web_session_open",
    "tfai_web_session_verify",
    "tfai_is_client", "tfai_is_client_subject",  # TFAI-DEC-R1C-001: one boolean each, asked by tfai_api_call and by the sign-in, before a call is verified
    "tfai_account_suspended",  # step 3 (banking 0052): one boolean, asked by tfai_api_call
    "tfai_page_auto",  # step 3 (banking 0051): works from the web session it is given, which it verifies itself
    "tfai_call_entry_ai",  # step 6 (banking 0067): like the entries above; it demands the secret of an open run of the platform's AI
    "tfai_web_register_form", "tfai_web_register", "tfai_web_terms",  # step 6: before there is an account; the first two work from the one-time registration they verify, the third gives the public terms
    "tfai_held",  # step 6: one boolean, whether results wait for the release of the CPA; asked by the pages and tools of a verified call
    "tfai_user_decision_gate",  # R1B-REV-012: a boolean about this transaction's own dry run; reads no company's data
}


@pytest.mark.req("INT-015")
@pytest.mark.req("CORE-007")
def test_the_wp03_definer_helpers_refuse_a_runtime_call_outside_its_verified_call(xw):
    """R1A2-REV-001: every SECURITY DEFINER helper of WP-02 and WP-03 that the runtime login may execute checks that it
    runs inside a call K3 verified in this transaction, for that call's user and context company. Called directly by
    tfai_app with no credential, with a context the login set itself, or inside company A's verified call naming
    company B or another user, each is refused (E-CALL-CONTEXT); a value of company B is never usable in company A's
    call. No other definer function the login may execute is new (UNGUARDED). Red before the correction: the direct
    calls ran for any company."""
    inst, a, b = xw["inst"], xw["cos"]["A"], xw["cos"]["B"]
    rows = inst.sql("SELECT p.proname, pg_get_function_identity_arguments(p.oid), p.prosrc LIKE '%%tfai_call_guard(%%' "
                    "FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' "
                    "AND p.prosecdef AND has_function_privilege('tfai_app', p.oid, 'EXECUTE')")
    assert {r[0] for r in rows if not r[2]} == UNGUARDED
    guarded = [(r[0], r[1]) for r in rows if r[2]]
    assert len(guarded) >= 36
    ua, ub = a["owner"]["id"], b["owner"]["id"]
    src_b = source(xw, "B")
    val_b = ok(submit(xw, src_b, co="B"))["values"][0]["value_id"]

    def call(name, args, company, user):
        vals, sql = [], []
        for arg in [x.strip() for x in args.split(",")] if args else []:
            pname, ptype = arg.split(" ", 1)
            if pname == "p_company":
                sql.append("%s::uuid"); vals.append(company)
            elif pname == "p_user":
                sql.append("%s::bigint"); vals.append(user)
            elif pname == "p_value":
                sql.append("%s::uuid"); vals.append(val_b)
            else:
                sql.append({"uuid": "gen_random_uuid()", "jsonb": "'{}'::jsonb", "text": "'X'", "integer": "1",
                            "boolean": "false", "text[]": "'{}'::text[]"}[ptype])
        return f"SELECT public.{name}({', '.join(sql)})", vals

    before = inst.sql("SELECT (SELECT count(*) FROM tfai_audit_event), (SELECT count(*) FROM tfai_extraction_record), "
                      "(SELECT count(*) FROM tfai_exception)")
    verified_a = [("SELECT public.tfai_api_authn(%s::jsonb)", [json.dumps(inst.cred(a["owner"]))]),
                  ("SELECT set_config('app.user_id', %s, true)", [str(ua)]),
                  ("SELECT set_config('app.company_id', %s, true)", [a["cid"]])]
    ctx_b = [("SELECT set_config('app.user_id', %s, true)", [str(ub)]),
             ("SELECT set_config('app.company_id', %s, true)", [b["cid"]])]
    for setup, company, user in (([], b["cid"], ub), (ctx_b, b["cid"], ub), (verified_a, b["cid"], ub),
                                 (verified_a, b["cid"], ua), (verified_a, a["cid"], ub)):
        for name, args in guarded:
            if setup is verified_a and "p_company" not in args and "p_user" not in args:
                continue  # value_usable and value_exists: checked below
            if setup is verified_a and company == a["cid"] and "p_user" not in args:
                continue  # a reader of A's own company in A's call is the call's own business
            if setup is verified_a and user == ua and "p_company" not in args:
                continue  # no company is named (client table, own device): the user of the call asks about the own ones
            q, v = call(name, args, company, user)
            with psycopg.connect(inst.app_dsn()) as c:
                for s_, a_ in setup:
                    c.execute(s_, a_)
                with pytest.raises(psycopg.Error) as e:
                    c.execute(q, v)
                assert e.value.diag.message_primary == "E-CALL-CONTEXT", (name, setup is verified_a, e.value)
    # inside company A's verified call, company B's value is neither usable nor known
    with psycopg.connect(inst.app_dsn()) as c:
        for s_, a_ in verified_a:
            c.execute(s_, a_)
        assert c.execute("SELECT public.tfai_value_usable(%s)", [val_b]).fetchone()[0] is False
    assert inst.sql("SELECT (SELECT count(*) FROM tfai_audit_event), (SELECT count(*) FROM tfai_extraction_record), "
                    "(SELECT count(*) FROM tfai_exception)") == before


# ---------------------------------------------------------------- the migration itself (keep last: it uses the module)
@pytest.mark.req("OPS-015")
def test_the_migration_is_reversible_only_while_no_extraction_record_exists(xw, tmp_path_factory):
    inst = xw["inst"]
    coa_seed.remove_seeded(inst.super_url())  # test only: the harness's charts, so the reverse reaches WP-03
    res = inst.manage("migrate", "--database", "operator", "sources", "0008_wp02_intake", check=False)
    # the document totals failure above opened a DOCUMENT_TOTAL_MISMATCH exception: E (0013) is reversed, D (0012) is refused
    assert res.returncode != 0 and "E-EXCEPTION-HISTORY" in res.stdout + res.stderr
    assert inst.sql("SELECT schema_head FROM tfai_instance") == [(14,)]
    with psycopg.connect(inst.super_url(), autocommit=True) as c:  # test only: take that history away to reach A's guard
        c.execute("SET session_replication_role = replica")
        c.execute("DELETE FROM tfai_exception WHERE code IN ('DOCUMENT_TOTAL_MISMATCH', 'CURRENCY_ARITHMETIC', "
                  "'REVIEW_REQUIRED') OR subject_type = 'EXTRACTED_VALUE'")
    res = inst.manage("migrate", "--database", "operator", "sources", "0008_wp02_intake", check=False)
    assert res.returncode != 0 and "E-EXTRACTION-HISTORY" in res.stdout + res.stderr
    # increments E (0013, CSV@2 records kept), D (0012), C (0011) and B (0010) had no history left here and were
    # reversed; A was refused
    assert inst.sql("SELECT schema_head FROM tfai_instance") == [(11,)]
    assert inst.sql("SELECT count(*) FROM tfai_tool WHERE name LIKE 'extraction\\_%%'") == [(3,)]
    t = Inst("wp03r", tmp_path_factory.mktemp("wp03-reverse")).install()

    def state():
        return t.sql("SELECT (SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                     "AND column_name = 'schema_head'), "
                     "(SELECT count(*) FROM pg_class WHERE relname IN ('tfai_extraction_record', 'tfai_extracted_value')), "
                     "(SELECT count(*) FROM tfai_tool WHERE name LIKE 'extraction\\_%%'), "
                     "(SELECT count(*) FROM pg_trigger WHERE tgname LIKE '%%value\\_guard'), "
                     "position('EXTRACTED_VALUE' IN pg_get_functiondef('public.tfai_wp_source_exists(text,uuid)'::regprocedure)) > 0, "
                     "position('value_id' IN pg_get_functiondef('public.tfai_content_from_input(jsonb,text)'::regprocedure)) > 0, "
                     "position('EXTRACTED_VALUE' IN (SELECT pg_get_constraintdef(oid) FROM pg_constraint "
                     "WHERE conname = 'tfai_workpaper_line_source_type_check')) > 0, "
                     "has_table_privilege('tfai_svc', 'public.tfai_currency', 'SELECT')")[0]

    assert state() == ("82", 2, 4, 3, True, True, True, True)  # increments B to F (0010 to 0014) and WP-04 A-G on top
    res = t.manage("migrate", "--database", "operator", "sources", "0008_wp02_intake", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("10", 0, 0, 0, False, False, False, False)
    assert t.sql("SELECT count(*) FROM tfai_bk.table_class WHERE tbl::text LIKE '%%tfai_extract%%'") == [(0,)]
    res = t.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("82", 2, 4, 3, True, True, True, True)
