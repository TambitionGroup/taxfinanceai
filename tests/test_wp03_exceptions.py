"""WP-03 increment D1, K3: exception management (FSD 1.0 Part B FU-21, FU-25 item 5; EXC-001 to EXC-005, BNK-003;
AT-061 in builder form; TFAI-DEC-R1A-002).

One isolated synthetic instance with two synthetic companies (tests/b19_world.Books: designated ledger, bank account,
statement mapping), each with two further synthetic bank accounts for the statement scenarios. Values are read by a
synthetic AI host from verified synthetic PDF sources. The tools are called as the runtime calls them (tfai_api_call).
Synthetic data only."""
import datetime
import hashlib
import uuid

import psycopg
import pytest

from . import coa_seed
from .b19_world import LINES, Books, Inst
from .conftest import synth_email


@pytest.fixture(scope="module")
def ew(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp03-exceptions")
    inst = Inst("wp03e", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-wp03e"), "--password-file", str(pw))
    cos = {n: Books(inst, n) for n in ("EA", "EB")}
    for bk in cos.values():
        gen = [t for t in inst.ok(bk.owner, "workpaper_template_list", company_id=bk.cid)["templates"]
               if t["template_id"] == "GENERIC_DRAFT_V1"][0]
        inst.ok(bk.owner, "workpaper_template_activate", company_id=bk.cid, template_id="GENERIC_DRAFT_V1",
                template_sha256=gen["sha256"])
        # further accounts before any proposal exists (a settings change makes the proposals of the company STALE)
        bk.acct2 = inst.settle(bk.owner, "account_register", company_id=bk.cid, kind="BANK", currency="CAD",
                               institution="Synthetic Bank", display_name="Savings", identifier="5555")["account_id"]
        bk.acct3 = inst.settle(bk.owner, "account_register", company_id=bk.cid, kind="BANK", currency="CAD",
                               institution="Synthetic Bank", display_name="Reserve", identifier="6666")["account_id"]
    yield {"inst": inst, "A": cos["EA"], "B": cos["EB"]}


# ---------------------------------------------------------------- helpers
def ok(res):
    assert res.get("ok") is True, res
    return res


def refused(res):
    assert res.get("ok") is False, res
    return res


def val(key, value, line=1):
    return {"key": key, "value": value, "locator": {"page": 1, "line": line}, "confidence": 0.97}


STATEMENT = [val("period_start", "2026-03-01"), val("period_end", "2026-03-31"), val("opening_balance", "1000.00"),
             val("closing_balance", "1150.00"), val("line.1.date", "2026-03-05", 10),
             val("line.1.amount", "200.00", 10), val("line.2.date", "2026-03-20", 11),
             val("line.2.amount", "-50.00", 11)]


def pdf(bk):
    data = f"%PDF-1.4 synthetic document {uuid.uuid4().hex}".encode()
    sid = bk.i.register(bk.usr, bk.cid, data, f"doc-{uuid.uuid4().hex[:6]}.pdf", media="application/pdf")
    cp = bk.i.sql("SELECT copy_file_id FROM tfai_custody_binding WHERE source_id = %s ORDER BY binding_no DESC LIMIT 1",
                  [sid])[0][0]
    # a PDF without a text layer opens UNSUPPORTED_FORMAT (MEDIUM) at its registration; the user resolves it once the
    # host has read the document (a confirmed reading never resolves it by itself, product rule 8)
    for (x,) in bk.i.sql("SELECT id::text FROM tfai_exception WHERE subject_id = %s AND code = 'UNSUPPORTED_FORMAT'",
                         [sid]):
        ok(bk.i.call(bk.owner, "exception_resolve", company_id=bk.cid, exception_id=x,
                     reason="Synthetic: read on the host path"))
    return {"source_id": sid, "copy_file_id": cp, "sha256": hashlib.sha256(data).hexdigest()}


def reading(bk, values=STATEMENT, kind="BANK_STATEMENT", src=None, supersedes=None, confirm=True):
    """A host reading of a verified synthetic PDF; its present values confirmed by the user unless ``confirm`` is
    false. Returns ({key: value_id}, record, source)."""
    i = bk.i
    src = src or pdf(bk)
    body = {"company_id": bk.cid, "source_id": src["source_id"], "copy_file_id": src["copy_file_id"], "host": "claude",
            "model": "synthetic-model-1", "observed_sha256": src["sha256"],
            "classification": {"kind": kind, "evidence": ["synthetic header"]}, "values": values}
    if kind == "BANK_STATEMENT":
        body["account_last4"] = "4321"
    if supersedes:
        body["supersedes_record_id"] = supersedes
    rec = ok(i.call(bk.owner, "extraction_submit", **body))
    if confirm:
        rec = ok(i.web_call(bk.owner, "extraction_confirm", company_id=bk.cid, record_id=rec["record_id"],
                        decisions=[{"value_id": v["value_id"], "value_sha256": v["value_sha256"], "decision": "CONFIRM"}
                                   for v in rec["values"] if v["present"]]))
    return {v["key"]: v["value_id"] for v in rec["values"]}, rec, src


def statement(bk, acct, day, opening_minor, closing_minor=None, amount_minor=-12000):
    """A one-line CSV statement of ``acct`` on ``day``; the printed closing defaults to the computed one."""
    i = bk.i
    closing_minor = opening_minor + amount_minor if closing_minor is None else closing_minor
    csv = f"date,description,amount,ref\n{day},Synthetic {uuid.uuid4().hex[:6]},{amount_minor / 100:.2f},\n".encode()
    src = i.register(bk.usr, bk.cid, csv, f"st-{uuid.uuid4().hex[:8]}.csv", "text/csv")
    st = i.ok(bk.usr, "statement_import", company_id=bk.cid, source_id=src, account_id=acct, mapping_id=bk.smap,
              period_start=day, period_end=day, opening=f"{opening_minor / 100:.2f}",
              closing=f"{closing_minor / 100:.2f}")["statement_id"]
    line = str(i.sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s", [st])[0][0])
    return st, line


def proposal_on(bk, line=None, value_id=None, day="2026-05-01", submit=True):
    """An EXPENSE proposal submitted for approval, on a statement line (its event) and resting on ``value_id``."""
    i, cid = bk.i, bk.cid
    if line is None:
        bk.n += 1
        day = f"2026-04-{bk.n:02d}"
        opening = bk.opening(day)
        _, line = statement(bk, bk.acct, day, opening)
    ev = i.ok(bk.usr, "event_confirm", company_id=cid, kind="EXPENSE", members=[["TXN_LINE", line]])["event_id"]
    lines = [dict(LINES[0], value_id=value_id) if value_id else LINES[0], LINES[1]]
    p = i.ok(bk.usr, "proposal_create", company_id=cid, kind="EXPENSE", economic_event_id=ev,
             content={"entry_date": day, "memo": "Synthetic chair", "lines": lines})
    p = i.ok(bk.usr, "proposal_validate", company_id=cid, proposal_id=p["proposal_id"], lock_version=p["lock_version"])
    if not submit:
        return p
    return i.ok(bk.usr, "proposal_submit", company_id=cid, proposal_id=p["proposal_id"], lock_version=p["lock_version"])


def decide(bk, p):
    return bk.i.call(bk.owner, "proposal_decide", company_id=bk.cid, proposal_id=p["proposal_id"],
                     lock_version=p["lock_version"], version_no=p["version_no"], content_sha256=p["content_sha256"],
                     decision="APPROVE")


def completion(bk, p):
    return ok(bk.i.call(bk.owner, "dependency_status", company_id=bk.cid, consumer_kind="PROPOSAL",
                        consumer_id=p["proposal_id"]))["completion"]


def exceptions(bk, **filt):
    return ok(bk.i.call(bk.owner, "exception_list", company_id=bk.cid, **filt))


def on_subject(bk, subject_id, code=None):
    q = ("SELECT id::text, code, risk, status, evidence_refs FROM tfai_exception WHERE subject_id = %s "
         "AND code <> 'UNSUPPORTED_FORMAT'")
    rows = bk.i.sql(q + (" AND code = %s" if code else "") + " ORDER BY raised_at, id",
                    [subject_id, code] if code else [subject_id])
    return [dict(zip(("id", "code", "risk", "status", "refs"), r)) for r in rows]


def today(i):
    return i.sql("SELECT tfai_today()")[0][0]


# ---------------------------------------------------------------- EXC-002 floors and thresholds
@pytest.mark.req("EXC-002")
def test_a_threshold_raises_the_risk_of_later_exceptions_and_never_goes_below_the_floor(ew):
    i, a, b = ew["inst"], ew["A"], ew["B"]
    lst = exceptions(b)
    assert lst["floors"]["BALANCE_MISMATCH"] == "HIGH" and lst["floors"]["CROSS_COMPANY_REFERENCE"] == "HIGH"
    assert lst["thresholds"] == {}

    def thr(**inp):
        return i.call(b.owner, "exception_threshold_set", company_id=b.cid, **inp)

    r = refused(thr(code="BALANCE_MISMATCH", risk="MEDIUM", reason="Synthetic lower"))
    assert (r["code"], r["reason"]) == ("E-RISK-FLOOR", "FLOOR_HIGH")
    assert refused(thr(code="REVIEW_REQUIRED", risk="URGENT", reason="Synthetic"))["code"] == "E-INPUT-RISK"
    assert refused(thr(code="REVIEW_REQUIRED", risk="HIGH", reason="  "))["code"] == "E-INPUT-REASON"
    assert refused(thr(code="x", risk="HIGH", reason="Synthetic"))["code"] == "E-INPUT-CODE"
    assert ok(thr(code="BALANCE_MISMATCH", risk="CRITICAL", reason="Synthetic stricter"))["version_no"] == 1
    assert ok(thr(code="REVIEW_REQUIRED", risk="MEDIUM", reason="Synthetic first"))["version_no"] == 1
    assert ok(thr(code="REVIEW_REQUIRED", risk="HIGH", reason="Synthetic second"))["version_no"] == 2
    assert ok(thr(code="CURRENCY_ARITHMETIC", risk="HIGH", reason="Synthetic FX strict"))["version_no"] == 1
    assert exceptions(b)["thresholds"] == {"BALANCE_MISMATCH": "CRITICAL", "REVIEW_REQUIRED": "HIGH",
                                           "CURRENCY_ARITHMETIC": "HIGH"}
    assert exceptions(a)["thresholds"] == {}  # a company's threshold is its own
    # the threshold applies at the raise: B's REVIEW_REQUIRED asked LOW is HIGH, A's stays LOW
    sb, sa = pdf(b), pdf(a)
    xb = ok(i.call(b.owner, "exception_raise", company_id=b.cid, subject_type="SOURCE", subject_id=sb["source_id"],
                   code="REVIEW_REQUIRED", risk="LOW", note="Synthetic review"))
    xa = ok(i.call(a.owner, "exception_raise", company_id=a.cid, subject_type="SOURCE", subject_id=sa["source_id"],
                   code="REVIEW_REQUIRED", risk="LOW", note="Synthetic review"))
    assert (xb["risk"], xa["risk"]) == ("HIGH", "LOW")
    assert i.sql("SELECT detail->>'from', detail->>'to', detail->>'threshold' FROM tfai_audit_event "
                 "WHERE action = 'EXCEPTION_RISK_RAISED' AND subject_ref = %s",
                 ["exception:" + xb["exception_id"]]) == [("LOW", "HIGH", "HIGH")]
    # the floor holds whatever writes the row (here a direct insert of the K3 role's shape)
    with psycopg.connect(i.super_url(), autocommit=True) as c:
        fid = c.execute("INSERT INTO tfai_exception (id, company_id, code, risk, subject_type, subject_id, evidence_refs, "
                        "raised_by_kind, status, raised_at, resolution_reason, resolution_evidence) VALUES "
                        "(gen_random_uuid(), %s, 'RECEIPT_CONFLICT', 'LOW', 'SOURCE', %s, '{\"note\": \"synthetic\"}', "
                        "'SYSTEM', 'OPEN', now(), '', '') RETURNING id::text", [a.cid, sa["source_id"]]).fetchone()[0]
        assert c.execute("SELECT risk FROM tfai_exception WHERE id = %s", [fid]).fetchone() == ("HIGH",)
        # thresholds are append-only; the floor list changes only with a migration
        with pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
            c.execute("UPDATE tfai_exception_threshold SET risk = 'LOW' WHERE company_id = %s", [b.cid])
        with pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
            c.execute("DELETE FROM tfai_exception_floor WHERE code = 'BALANCE_MISMATCH'")
    # an existing exception keeps its risk: the threshold is never applied backwards
    ok(thr(code="REVIEW_REQUIRED", risk="CRITICAL", reason="Synthetic third"))
    assert on_subject(b, sb["source_id"])[0]["risk"] == "HIGH"


# ---------------------------------------------------------------- EXC-005 owner, review date, overdue first
@pytest.mark.req("EXC-005")
def test_every_exception_has_an_owner_and_a_review_date_and_overdue_ones_come_first(ew):
    i, a = ew["inst"], ew["A"]
    d0 = today(i)
    got = {}
    for risk, days in (("CRITICAL", 1), ("HIGH", 7), ("MEDIUM", 30)):
        x = ok(i.call(a.owner, "exception_raise", company_id=a.cid, subject_type="SOURCE", subject_id=pdf(a)["source_id"],
                      code="REVIEW_REQUIRED", risk=risk, note=f"Synthetic {risk.lower()} review"))
        assert x["next_review_on"] == (d0 + datetime.timedelta(days=days)).isoformat()
        got[risk] = x["exception_id"]
    # the MEDIUM one is overdue (its review date is moved into the past by the test)
    i.sql("UPDATE tfai_exception SET next_review_on = %s WHERE id = %s", [d0 - datetime.timedelta(days=2), got["MEDIUM"]])
    lst = exceptions(a)["exceptions"]
    assert (lst[0]["exception_id"], lst[0]["overdue"], lst[0]["status"]) == (got["MEDIUM"], True, "OPEN")
    assert all(x["owner_user_id"] == a.owner["id"] for x in lst)  # the one user of the company owns them
    assert [x["exception_id"] for x in lst if x["exception_id"] in got.values()] == [
        got["MEDIUM"], got["CRITICAL"], got["HIGH"]]
    wl = ok(i.call(a.owner, "worklist", company_id=a.cid))["exceptions"]
    assert wl["overdue"] >= 1 and wl["open"][0]["exception_id"] == got["MEDIUM"]
    # the subject types a user may raise REVIEW_REQUIRED on; an unknown subject or code is refused
    assert refused(i.call(a.owner, "exception_raise", company_id=a.cid, subject_type="WORKPAPER",
                          subject_id=str(uuid.uuid4()), code="REVIEW_REQUIRED", note="Synthetic"))["code"] == \
        "E-INPUT-SUBJECT"
    assert refused(i.call(a.owner, "exception_raise", company_id=a.cid, subject_type="STATEMENT",
                          subject_id=str(uuid.uuid4()), code="REVIEW_REQUIRED", note="Synthetic"))["code"] == "E-NOT-FOUND"
    assert refused(i.call(a.owner, "exception_raise", company_id=a.cid, subject_type="SOURCE",
                          subject_id=pdf(a)["source_id"], code="BALANCE_MISMATCH", note="Synthetic"))["code"] == \
        "E-INPUT-CODE"


# ---------------------------------------------------------------- EXC-001 document and FX checks
@pytest.mark.req("EXC-001")
def test_document_lines_and_currency_arithmetic_are_checked_and_raise_their_exceptions(ew):
    i, a, b = ew["inst"], ew["A"], ew["B"]
    inv = [val("subtotal", "100.00"), val("tax_amount", "13.00"), val("total", "113.00"),
           val("line.1.amount", "60.00", 5), val("line.2.amount", "30.00", 6)]
    _, rec, src = reading(a, inv, kind="INVOICE", confirm=False)
    assert rec["validation"]["check_set"] == "TFAI-CHK-2"
    assert rec["validation"]["failed"] == [{"check": "LINES", "keys": ["subtotal", "line.1.amount", "line.2.amount"]}]
    exc = on_subject(a, src["source_id"])
    assert [(x["code"], x["risk"], x["refs"]) for x in exc] == [
        ("DOCUMENT_TOTAL_MISMATCH", "HIGH", {"check": "LINES", "record_id": rec["record_id"]})]
    # lines that add up pass; a total without a subtotal is the base
    good = [val("total", "90.00"), val("line.1.amount", "60.00", 5), val("line.2.amount", "30.00", 6)]
    assert "LINES" in reading(a, good, kind="RECEIPT", confirm=False)[1]["validation"]["passed"]
    # FX: foreign amount x rate = converted amount within 0.01, on any kind
    fx = [val("foreign_amount", "100.00"), val("fx_rate", "1.3512"), val("converted_amount", "135.12")]
    assert "FX" in reading(a, fx, kind="OTHER", confirm=False)[1]["validation"]["passed"]
    fx[2] = val("converted_amount", "135.20")
    _, rec, src = reading(a, fx, kind="OTHER", confirm=False)
    assert rec["validation"]["failed"] == [{"check": "FX", "keys": ["foreign_amount", "fx_rate", "converted_amount"]}]
    x = on_subject(a, src["source_id"])
    assert [(e["code"], e["risk"]) for e in x] == [("CURRENCY_ARITHMETIC", "MEDIUM")]
    assert i.sql("SELECT next_review_on FROM tfai_exception WHERE id = %s", [x[0]["id"]]) == [
        (today(i) + datetime.timedelta(days=30),)]
    fx[1] = val("fx_rate", "1,35")
    assert reading(a, fx, kind="OTHER", confirm=False)[1]["validation"]["failed"] == [
        {"check": "FORMAT", "keys": ["fx_rate"]}]
    # company B's threshold raises the same failure to HIGH
    fx[1] = val("fx_rate", "1.3512")
    _, rec, src = reading(b, fx, kind="OTHER", confirm=False)
    assert [(e["code"], e["risk"]) for e in on_subject(b, src["source_id"])] == [("CURRENCY_ARITHMETIC", "HIGH")]


# ---------------------------------------------------------------- FU-21 resolution paths and dispositions
@pytest.mark.req("EXC-001")
@pytest.mark.req("EXC-003")
def test_a_check_exception_is_resolved_only_by_a_passing_superseding_extraction(ew):
    i, a = ew["inst"], ew["A"]
    bad = [v if v["key"] != "closing_balance" else val("closing_balance", "1149.00") for v in STATEMENT]
    vals, rec, src = reading(a, bad)
    exc = on_subject(a, src["source_id"], "BALANCE_MISMATCH")
    assert [(e["refs"]["check"], e["status"]) for e in exc] == [("TOTALS", "OPEN")]
    # confirming the values does not clear it, and the user cannot resolve a check exception by hand
    assert refused(i.call(a.owner, "exception_resolve", company_id=a.cid, exception_id=exc[0]["id"],
                          reason="Synthetic", evidence="Synthetic"))["code"] == "E-INPUT-CODE"
    # a result resting on the failed reading is blocked by the exception on its source
    p = proposal_on(a, value_id=vals["line.1.amount"])
    c = completion(a, p)
    assert c["status"] == "BLOCKED" and [x["exception_id"] for x in c["exceptions"]] == [exc[0]["id"]]
    r = refused(decide(a, p))
    assert (r["code"], r["exception_id"]) == ("E-DEP-BLOCKED", exc[0]["id"])
    # a superseding reading that fails again keeps it open; one that passes resolves it with the acting user
    reading(a, bad, src=src, supersedes=rec["record_id"])
    assert on_subject(a, src["source_id"], "BALANCE_MISMATCH")[0]["status"] == "OPEN"
    last = i.sql("SELECT id::text FROM tfai_extraction_record WHERE source_id = %s ORDER BY created_at DESC LIMIT 1",
                 [src["source_id"]])[0][0]
    _, good, _ = reading(a, STATEMENT, src=src, supersedes=last)
    res = i.sql("SELECT status, resolution_reason, resolved_by_id, resolution_evidence FROM tfai_exception "
                "WHERE subject_id = %s AND code = 'BALANCE_MISMATCH' ORDER BY raised_at", [src["source_id"]])
    assert {r[:3] for r in res} == {("RESOLVED", "SUPERSEDED_BY_PASSING_EXTRACTION", a.owner["id"])}
    assert all(r[3] == "extraction record " + good["record_id"] for r in res)
    # the proposal is no longer blocked by it (it rests on a superseded value: it needs its recompute)
    assert completion(a, p)["exceptions"] == []
    assert refused(decide(a, p))["code"] == "E-DEP-STALE"


@pytest.mark.req("EXC-005")
@pytest.mark.req("EXC-003")
def test_a_disposition_clears_the_open_item_but_keeps_blocking_what_depends_on_it(ew):
    i, a = ew["inst"], ew["A"]
    inv = [val("subtotal", "100.00"), val("tax_amount", "13.00"), val("total", "113.50"), val("line.1.amount", "100.00")]
    vals, rec, src = reading(a, inv, kind="BILL")
    x = on_subject(a, src["source_id"], "DOCUMENT_TOTAL_MISMATCH")[0]
    wp = ok(i.call(a.owner, "workpaper_create", company_id=a.cid, template_id="GENERIC_DRAFT_V1", title="Synthetic bills",
                   period_start="2026-01-01", period_end="2026-12-31"))["workpaper_id"]
    ok(i.call(a.owner, "workpaper_line_add", company_id=a.cid, workpaper_id=wp, category="Bills", description="Bill total",
              amount="113.50", currency="CAD", source_type="EXTRACTED_VALUE", source_id=vals["total"]))

    def disp(**inp):
        return i.call(a.owner, "exception_disposition", company_id=a.cid, **inp)

    assert refused(disp(exception_id=x["id"], disposition="SOURCE_STATEMENT_DEFECTIVE", note="Synthetic"))["code"] == \
        "E-INPUT-CODE"
    assert refused(disp(exception_id=x["id"], disposition="SOURCE_DOCUMENT_DEFECTIVE", note=" "))["code"] == \
        "E-INPUT-REASON"
    before = ok(i.call(a.owner, "worklist", company_id=a.cid))["exceptions"]["dispositioned"]
    d = ok(disp(exception_id=x["id"], disposition="SOURCE_DOCUMENT_DEFECTIVE", note="Synthetic supplier bill misprinted"))
    assert (d["status"], d["resolved"]) == ("DISPOSITIONED", False)
    assert refused(disp(exception_id=x["id"], disposition="SOURCE_DOCUMENT_DEFECTIVE", note="Again"))["code"] == \
        "E-STATE-TRANSITION"
    # it leaves the open items, stays OPEN in the register and keeps blocking its scope
    assert x["id"] not in [e["exception_id"] for e in exceptions(a)["exceptions"]]
    got = [e for e in exceptions(a, status="DISPOSITIONED")["exceptions"] if e["exception_id"] == x["id"]]
    assert got[0]["disposition"]["disposition"] == "SOURCE_DOCUMENT_DEFECTIVE" and got[0]["overdue"] is False
    assert on_subject(a, src["source_id"], "DOCUMENT_TOTAL_MISMATCH")[0]["status"] == "OPEN"
    wl = ok(i.call(a.owner, "worklist", company_id=a.cid))["exceptions"]
    assert wl["dispositioned"] == before + 1 and x["id"] not in [e["exception_id"] for e in wl["open"]]
    ex = ok(i.call(a.owner, "workpaper_export", company_id=a.cid, workpaper_id=wp))
    assert ex["completion"]["status"] == "BLOCKED"
    assert ex["completion"]["exceptions"][0]["status"] == "DISPOSITIONED"
    assert "## Completion\n\nBLOCKED" in ex["markdown"] and f"exception {x['id']}" in ex["markdown"]
    # a disposition is only for check exceptions, and it is append-only
    rq = ok(i.call(a.owner, "exception_raise", company_id=a.cid, subject_type="SOURCE", subject_id=src["source_id"],
                   code="REVIEW_REQUIRED", note="Synthetic"))
    assert refused(disp(exception_id=rq["exception_id"], disposition="SOURCE_DOCUMENT_DEFECTIVE",
                        note="Synthetic"))["code"] == "E-INPUT-CODE"
    with psycopg.connect(i.super_url(), autocommit=True) as c:
        with pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
            c.execute("UPDATE tfai_exception_disposition SET note = 'x' WHERE exception_id = %s", [x["id"]])


# ---------------------------------------------------------------- BNK-003 statement paths, AT-061 builder form
@pytest.mark.req("BNK-003")
@pytest.mark.req("EXC-004")
def test_a_statement_exception_blocks_only_what_rests_on_that_statement(ew):
    i, a, b = ew["inst"], ew["A"], ew["B"]
    st, line = statement(a, a.acct2, "2026-05-10", 50000, closing_minor=37900)  # computed 380.00, printed 379.00
    x = on_subject(a, st, "BALANCE_MISMATCH")
    assert [(e["risk"], e["refs"]["check"]) for e in x] == [("HIGH", "TOTALS")]
    blocked = proposal_on(a, line=line, day="2026-05-10", submit=False)
    assert blocked["valid"] is False and "OPEN_HIGH_EXCEPTION" in blocked["problems"]  # R0: the statement is a subject
    other = proposal_on(a)  # the main account
    other_b = proposal_on(b)  # the other company
    c = completion(a, blocked)
    assert c["status"] == "BLOCKED" and [(e["exception_id"], e["subject_type"]) for e in c["exceptions"]] == [
        (x[0]["id"], "STATEMENT")]
    assert completion(a, other)["status"] == "COMPLETE" and completion(b, other_b)["status"] == "COMPLETE"
    assert ok(decide(a, other))["status"] == "APPROVED_PENDING_POSTING"
    assert ok(decide(b, other_b))["status"] == "APPROVED_PENDING_POSTING"
    scope = ok(i.call(a.owner, "exception_raise", company_id=a.cid, subject_type="STATEMENT", subject_id=st,
                      code="REVIEW_REQUIRED", risk="LOW", note="Synthetic look again"))["scope"]
    assert [(s["kind"], s["id"]) for s in scope] == [("PROPOSAL", blocked["proposal_id"])]

    # the institution's confirmation of the closing balance: a value read from its own source, confirmed by the user
    def confirm_with(amount, kind="OTHER", key="closing_balance"):
        v, _, _ = reading(a, [val(key, amount)], kind=kind)
        return i.call(a.owner, "statement_balance_confirm", company_id=a.cid, statement_id=st, value_id=v[key])

    r = refused(confirm_with("379.00"))
    assert (r["code"], r["reason"]) == ("E-BALANCE-UNCONFIRMED", "CONFIRMED_BALANCE_DIFFERS")
    r = refused(confirm_with("380.00", key="total"))
    assert (r["code"], r["reason"]) == ("E-BALANCE-UNCONFIRMED", "NOT_A_CONFIRMATION")
    unconfirmed, _, _ = reading(a, [val("closing_balance", "380.00")], kind="OTHER", confirm=False)
    assert refused(i.call(a.owner, "statement_balance_confirm", company_id=a.cid, statement_id=st,
                          value_id=unconfirmed["closing_balance"]))["code"] == "E-VALUE-UNCONFIRMED"
    res = ok(confirm_with("380.00"))
    assert res["resolved_exception_ids"] == [x[0]["id"]] and res["confirmed_closing_minor"] == 38000
    assert i.sql("SELECT status, resolution_reason FROM tfai_exception WHERE id = %s", [x[0]["id"]]) == [
        ("RESOLVED", "BALANCE_CONFIRMED_BY_INSTITUTION")]
    assert refused(confirm_with("380.00"))["code"] == "E-STATE-TRANSITION"  # nothing left to resolve
    # the LOW review keeps the proposal listed, not blocked: it is validated, submitted and approved
    c = completion(a, blocked)
    assert c["status"] == "COMPLETED_WITH_EXCEPTIONS" and [e["risk"] for e in c["exceptions"]] == ["LOW"]
    p = ok(i.call(a.usr, "proposal_validate", company_id=a.cid, proposal_id=blocked["proposal_id"],
                  lock_version=blocked["lock_version"]))
    assert p["valid"] is True
    p = ok(i.call(a.usr, "proposal_submit", company_id=a.cid, proposal_id=p["proposal_id"], lock_version=p["lock_version"]))
    assert ok(decide(a, p))["status"] == "APPROVED_PENDING_POSTING"


@pytest.mark.req("BNK-003")
def test_a_statement_that_fills_a_gap_resolves_the_continuity_gap(ew):
    i, a = ew["inst"], ew["A"]
    st1, _ = statement(a, a.acct3, "2026-06-01", 100000)  # closes at 998.80
    st3, _ = statement(a, a.acct3, "2026-06-20", 90000)  # opens at 900.00: a gap after st1
    gap = on_subject(a, st3, "CONTINUITY_GAP")
    assert [(g["status"], g["refs"]["other_statement_id"]) for g in gap] == [("OPEN", st1)]
    # the user cannot close it by hand or by a disposition of a gap that is not defective
    assert refused(i.call(a.owner, "exception_resolve", company_id=a.cid, exception_id=gap[0]["id"],
                          reason="Synthetic", evidence="Synthetic"))["code"] == "E-INPUT-CODE"
    # a statement between them that does not close at st3's opening leaves it open (and opens its own gap)
    st2, _ = statement(a, a.acct3, "2026-06-10", 99880, closing_minor=None, amount_minor=-5000)
    assert on_subject(a, st3, "CONTINUITY_GAP")[0]["status"] == "OPEN"
    # the missing statement that closes exactly at st3's opening fills the gap
    st2b, _ = statement(a, a.acct3, "2026-06-15", 94880, amount_minor=-4880)
    res = i.sql("SELECT status, resolution_reason, resolution_evidence FROM tfai_exception WHERE id = %s", [gap[0]["id"]])
    assert res == [("RESOLVED", "GAP_FILLED_BY_STATEMENT", "statement " + st2b)]
    assert st2 != st2b


# ---------------------------------------------------------------- EXC-003 completion in the DRAFT workpaper export
@pytest.mark.req("EXC-003")
def test_the_workpaper_export_states_its_completion_and_lists_the_exceptions_in_scope(ew):
    i, a = ew["inst"], ew["A"]
    vals, rec, src = reading(a)
    wp = ok(i.call(a.owner, "workpaper_create", company_id=a.cid, template_id="GENERIC_DRAFT_V1",
                   title="Synthetic completion", period_start="2026-01-01", period_end="2026-12-31"))["workpaper_id"]
    ok(i.call(a.owner, "workpaper_line_add", company_id=a.cid, workpaper_id=wp, category="Bank",
              description="Closing balance", amount="1150.00", currency="CAD", source_type="EXTRACTED_VALUE",
              source_id=vals["closing_balance"]))
    ex = ok(i.call(a.owner, "workpaper_export", company_id=a.cid, workpaper_id=wp))
    assert ex["completion"] == {"status": "COMPLETE", "exceptions": []}
    assert "## Completion\n\nCOMPLETE\n\n## Exceptions\n\n- None" in ex["markdown"]
    info = ok(i.call(a.owner, "exception_raise", company_id=a.cid, subject_type="EXTRACTED_VALUE",
                     subject_id=vals["closing_balance"], code="REVIEW_REQUIRED", risk="INFO", note="Synthetic note"))
    assert ok(i.call(a.owner, "workpaper_export", company_id=a.cid, workpaper_id=wp))["completion"]["status"] == "COMPLETE"
    med = ok(i.call(a.owner, "exception_raise", company_id=a.cid, subject_type="SOURCE", subject_id=src["source_id"],
                    code="REVIEW_REQUIRED", risk="MEDIUM", note="Synthetic check the page"))
    ex = ok(i.call(a.owner, "workpaper_export", company_id=a.cid, workpaper_id=wp))
    assert ex["completion"]["status"] == "COMPLETED_WITH_EXCEPTIONS"
    assert [e["exception_id"] for e in ex["completion"]["exceptions"]] == [med["exception_id"], info["exception_id"]]
    assert f"- REVIEW_REQUIRED (MEDIUM, OPEN) on source {src['source_id']}, exception {med['exception_id']}" in ex["markdown"]
    ok(i.call(a.owner, "exception_raise", company_id=a.cid, subject_type="SOURCE", subject_id=src["source_id"],
              code="REVIEW_REQUIRED", risk="HIGH", note="Synthetic wrong account"))
    ex = ok(i.call(a.owner, "workpaper_export", company_id=a.cid, workpaper_id=wp))
    assert ex["completion"]["status"] == "BLOCKED" and "## Completion\n\nBLOCKED" in ex["markdown"]
    # the same state gives the same export
    assert ok(i.call(a.owner, "workpaper_export", company_id=a.cid, workpaper_id=wp))["markdown"] == ex["markdown"]


# ---------------------------------------------------------------- the migration itself (keep last)
@pytest.mark.req("OPS-015")
def test_the_migration_is_reversible_only_while_no_exception_history_exists(ew, tmp_path_factory):
    inst = ew["inst"]
    coa_seed.remove_seeded(inst.super_url())  # test only: the harness's charts, so the reverse reaches WP-03
    res = inst.manage("migrate", "--database", "operator", "sources", "0011_wp03_dependency", check=False)
    assert res.returncode != 0 and "E-EXCEPTION-HISTORY" in res.stdout + res.stderr
    assert inst.sql("SELECT schema_head FROM tfai_instance") == [(14,)]
    t = Inst("wp03er", tmp_path_factory.mktemp("wp03e-reverse")).install()

    def defs():
        return t.sql("SELECT md5(string_agg(pg_get_functiondef(p.oid), '' ORDER BY p.proname)) FROM pg_proc p "
                     "JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname IN "
                     "('tfai_tool_exception_resolve', 'tfai_worklist_b09', 'tfai_tool_worklist', "
                     "'tfai_dependency_status_do', 'tfai_tool_workpaper_export', 'tfai_tool_exception_raise', "
                     "'tfai_tool_exception_list', 'tfai_dep_verdict', 'tfai_extraction_statement_check', "
                     "'tfai_extract_validate', 'tfai_extract_key_type')")[0][0]

    def state():
        return t.sql("SELECT (SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                     "AND column_name = 'schema_head'), "
                     "(SELECT count(*) FROM pg_class WHERE relname LIKE 'tfai\\_exception\\_%%' AND relkind = 'r'), "
                     "(SELECT count(*) FROM tfai_tool WHERE name IN ('exception_threshold_set', 'exception_disposition', "
                     "'statement_balance_confirm')), "
                     "(SELECT count(*) FROM tfai_exception_subject WHERE type = 'EXTRACTED_VALUE'), "
                     "(SELECT count(*) FROM pg_trigger WHERE tgname IN ('tfai_exception_risk', 'tfai_statement_gap_fill')), "
                     "has_column_privilege('tfai_svc', 'public.tfai_exception', 'status', 'UPDATE'), "
                     # D2: the figure trace store, its tool and its line trigger
                     "(SELECT count(*) FROM pg_class WHERE relname LIKE 'tfai\\_figure\\_trace%%' AND relkind = 'r'), "
                     "(SELECT count(*) FROM tfai_tool WHERE name = 'figure_trace'), "
                     "(SELECT count(*) FROM pg_trigger WHERE tgname = 'tfai_trace_workpaper_line'), "
                     "(SELECT count(*) FROM tfai_bk.table_class WHERE tbl::text LIKE '%%tfai_figure_trace%%')")[0]

    assert state() == ("37", 4, 3, 1, 2, True, 2, 1, 1, 2)
    patched = defs()
    res = t.manage("migrate", "--database", "operator", "sources", "0011_wp03_dependency", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("13", 1, 0, 0, 0, False, 0, 0, 0, 0)  # the R0 subject registry stays
    assert defs() != patched
    assert t.sql("SELECT count(*) FROM tfai_bk.table_class WHERE tbl::text LIKE '%%tfai_exception_%%'") == [(1,)]
    res = t.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("37", 4, 3, 1, 2, True, 2, 1, 1, 2) and defs() == patched
