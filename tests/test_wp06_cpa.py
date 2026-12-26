"""WP-06 increment E, K3: CPA adjustments and the ledger items of the close checklist (FSD 1.0 Part B FU-18 §21, FU-16
§19; LED-004, CLS-001; TFAI-DEC-R1B-001).

LED-004 builder fixture: a CPA report read by the host and confirmed by the user, with two book adjustments (aje_1:
accrued office supplies 300.00; aje_2: bank fees 50.00) and one tax-only adjustment (aje_3: half of meals, 1,200.00).
The book ones become ledger correction requests with memo tokens and stay IDENTIFIED until a ledger export shows each
entry exactly: the export that shows aje_1 only leaves aje_2 IDENTIFIED and the close checklist's CPA_ADJUSTMENTS item
UNSATISFIED; the next export shows aje_2 and the item is SATISFIED. The tax-only one is never booked: it is a line of
the 2026 tax workpaper (a book-tax difference, CPA confirmation required) sourced to the CPA's report. Synthetic data
only."""
import uuid

import pytest

from .b19_world import Books, Inst
from .test_wp01_settings import TAX_NONE, account, fiscal, profile
from .test_wp03_dependency import activate_template, workpaper
from .test_wp05_chain import pdf_reading
from .test_wp05_match import world
from .test_wp06_reports import AGING_COLS, AR

BASE = [("E-1", "J-1", "2026-03-02", "6200 Office", "50.00", "", "Supplies"),
        ("E-1", "J-1", "2026-03-02", "1000 Bank", "", "50.00", "Contra")]
AJE_1 = [("aje_1.date", "2026-11-30"), ("aje_1.description", "Accrued office supplies"),
         ("aje_1.line.1.account_code", "6200 Office"), ("aje_1.line.1.debit", "300.00"),
         ("aje_1.line.2.account_code", "2100 Payable"), ("aje_1.line.2.credit", "300.00")]
AJE_2 = [("aje_2.date", "2026-11-30"), ("aje_2.description", "Bank fees not recorded"),
         ("aje_2.line.1.account_code", "6100 Fees"), ("aje_2.line.1.debit", "50.00"),
         ("aje_2.line.2.account_code", "1000 Bank"), ("aje_2.line.2.credit", "50.00")]
AJE_3 = [("aje_3.date", "2026-11-30"), ("aje_3.description", "Half of meals and entertainment"),
         ("aje_3.amount", "1200.00")]


def accept_settings(bk):
    """The company's settings, with the fiscal years 2025 (FINALIZED) and 2026 (OPEN) and its R0 ledger designation."""
    i = bk.i
    lmap = i.sql("SELECT snapshot_mapping_id::text FROM tfai_ledger_designation WHERE company_id = %s "
                 "AND superseded_at IS NULL", [bk.cid])[0][0]
    st = i.ok(bk.owner, "settings_get", company_id=bk.cid)
    content = {"profile": profile(), "tax": dict(TAX_NONE), "fiscal": fiscal(), "accounts": [account(bk.acct)],
               "ledger": {"F-090": "Synthetic Books", "F-096": bk.identity, "F-097": bk.readback_key, "F-098": lmap}}
    for k in ("skills", "reports"):
        if (st.get("accepted") or {}).get("content", {}).get(k) is not None:
            content[k] = st["accepted"]["content"][k]
    v = i.ok(bk.owner, "settings_submit", company_id=bk.cid, base_version_no=st["current_version_no"] or 0,
             content=content, unresolved=[])["settings"]
    if v["state"] == "PENDING_CONFIRMATION":
        v = i.ok(bk.owner, "settings_confirm", company_id=bk.cid, version_no=v["version_no"],
                 content_sha256=v["content_sha256"])
        v = v.get("settings", v)
    assert v["state"] == "ACCEPTED", v


@pytest.fixture(scope="module")
def cw(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "6e")
    bk = Books(inst, "LE")
    accept_settings(bk)
    activate_template(bk)
    wp = workpaper(bk, "Synthetic 2026 tax")
    src, rec = pdf_reading(bk, AJE_1 + AJE_2 + AJE_3, kind="OTHER", label="cpa-report")
    s1 = bk.snapshot(BASE)
    yield {"inst": inst, "bk": bk, "wp": wp, "src": src, "rec": rec, "s1": s1}


def record(w, rec=None, **kw):
    bk = w["bk"]
    return w["inst"].decide(bk.owner, "cpa_adjustment_record", company_id=bk.cid,
                            record_id=(rec or w["rec"])["record_id"], **kw)


def checklist(w, period_date="2026-06-15"):
    bk = w["bk"]
    return {i["item"]: i for i in w["inst"].ok(bk.owner, "close_checklist", company_id=bk.cid,
                                               period_date=period_date)["items"]}


def entry(journal, lines, memo, day="2026-11-30"):
    return [(f"E-{journal}", journal, day, acct, dr, cr, memo if n == 0 else "Contra")
            for n, (acct, dr, cr) in enumerate(lines)]


# ---------------------------------------------------------------- LED-004
@pytest.mark.req("LED-004")
def test_book_adjustments_stay_identified_until_the_ledger_shows_each_and_a_tax_only_one_is_a_workpaper_line(cw):
    i, bk = cw["inst"], cw["bk"]
    a1 = record(cw, locator="aje_1", kind="BOOK")
    assert a1["ok"] is True, a1
    assert (a1["outcome"], a1["kind"], a1["state"], a1["period"], a1["entry_date"], a1["currency"]) == (
        "RECORDED", "BOOK", "IDENTIFIED", "FY2026-12-31", "2026-11-30", "CAD")
    assert a1["lines"] == [{"account": "6200 Office", "side": "DEBIT", "amount": "300.00"},
                           {"account": "2100 Payable", "side": "CREDIT", "amount": "300.00"}]
    assert (a1["source_id"], a1["description"], len(a1["value_ids"])) == (cw["src"], "Accrued office supplies", 6)
    assert "amount" not in a1 and "workpaper" not in a1
    req1 = a1["correction"]
    assert req1["state"] == "INSTRUCTED"
    # the correction request: a new entry with the adjustment's lines, from the CPA adjustment
    listed = {r["request_id"]: r for r in i.ok(bk.owner, "ledger_change_list", company_id=bk.cid)["requests"]}
    r1 = listed[req1["request_id"]]
    assert (r1["origin"], r1["token"], r1["instructions"]["action"]) == ({"kind": "CPA_ADJUSTMENT"}, req1["token"],
                                                                        "ADD_ENTRY")
    assert r1["instructions"]["lines"] == a1["lines"] and r1["instructions"]["entry_date"] == "2026-11-30"
    assert r1["reason"] == "CPA adjustment aje_1: Accrued office supplies"
    # the same adjustment again: UNCHANGED, one request; another kind for it is refused
    again = record(cw, locator="aje_1", kind="BOOK")
    assert (again["outcome"], again["adjustment_id"]) == ("UNCHANGED", a1["adjustment_id"])
    assert record(cw, locator="aje_1", kind="TAX_ONLY", workpaper_id=cw["wp"])["code"] == "E-STATE-TRANSITION"
    assert len(i.ok(bk.owner, "ledger_change_list", company_id=bk.cid)["requests"]) == 1
    a2 = record(cw, locator="aje_2", kind="BOOK", target_entry_key=None)
    assert a2["ok"] is True and a2["state"] == "IDENTIFIED", a2
    req2 = a2["correction"]

    # the tax-only one: a line of the 2026 tax workpaper, sourced to the CPA's report, never a ledger request
    a3 = record(cw, locator="aje_3", kind="TAX_ONLY", workpaper_id=cw["wp"])
    assert a3["ok"] is True, a3
    assert (a3["kind"], a3["state"], a3["amount"], "lines" not in a3, "correction" not in a3) == (
        "TAX_ONLY", "IN_TAX_WORKPAPER", "1200.00", True, True)
    line_id = a3["workpaper"]["line_id"]
    assert a3["workpaper"] == {"workpaper_id": cw["wp"], "line_id": line_id}
    assert i.sql("SELECT category, amount_minor, currency, source_type, source_id::text, tax_status, description "
                 "FROM tfai_workpaper_line WHERE id = %s", [line_id]) == [
        ("BOOK_TAX_DIFFERENCE", 120_000, "CAD", "SOURCE", cw["src"], "CPA_CONFIRMATION_REQUIRED",
         "CPA tax-only adjustment aje_3: Half of meals and entertainment")]
    assert record(cw, locator="aje_3", kind="TAX_ONLY", workpaper_id=cw["wp"])["outcome"] == "UNCHANGED"
    assert i.sql("SELECT count(*) FROM tfai_workpaper_line WHERE workpaper_id = %s", [cw["wp"]]) == [(1,)]
    assert len(i.ok(bk.owner, "ledger_change_list", company_id=bk.cid)["requests"]) == 2

    # the close checklist: not verified in the ledger, naming each adjustment and its request
    item = checklist(cw)["CPA_ADJUSTMENTS"]
    assert (item["state"], item["detail"], item["delivered_by"], item["required_for"]) == (
        "UNSATISFIED", "NOT_VERIFIED_IN_LEDGER", None, "CPA_PACKAGE_READY")
    assert item["evidence"]["adjustments"] == [
        {"adjustment_id": a1["adjustment_id"], "locator": "aje_1", "kind": "BOOK", "state": "IDENTIFIED",
         "request_id": req1["request_id"]},
        {"adjustment_id": a2["adjustment_id"], "locator": "aje_2", "kind": "BOOK", "state": "IDENTIFIED",
         "request_id": req2["request_id"]},
        {"adjustment_id": a3["adjustment_id"], "locator": "aje_3", "kind": "TAX_ONLY", "state": "IN_TAX_WORKPAPER",
         "workpaper_line_id": line_id}]

    # the export that shows aje_1 exactly: aje_1 is VERIFIED_IN_LEDGER, aje_2 stays IDENTIFIED
    s2 = bk.snapshot(BASE + entry("J-A1", [("6200 Office", "300.00", ""), ("2100 Payable", "", "300.00")],
                                  f"CPA AJE 1 {req1['token']}"))
    cmp2 = i.ok(bk.owner, "ledger_compare", company_id=bk.cid, new_snapshot_id=s2["snapshot_id"])
    d2 = {d["entry_key"]: d for d in cmp2["differences"]}
    assert list(d2) == ["G:J-A1"] and d2["G:J-A1"]["explanation"] == "CORRECTION_REQUEST"
    assert cmp2["counts"]["corrected"] == 1 and cmp2["counts"]["unexpected"] == 0
    adj = {a["locator"]: a for a in i.ok(bk.owner, "cpa_adjustment_list", company_id=bk.cid,
                                         period_date="2026-06-15")["adjustments"]}
    assert [adj[k]["state"] for k in ("aje_1", "aje_2", "aje_3")] == ["VERIFIED_IN_LEDGER", "IDENTIFIED",
                                                                      "IN_TAX_WORKPAPER"]
    assert adj["aje_1"]["correction"]["state"] == "VERIFIED_IN_LEDGER"
    item = checklist(cw)["CPA_ADJUSTMENTS"]
    assert (item["state"], item["detail"]) == ("UNSATISFIED", "NOT_VERIFIED_IN_LEDGER")
    assert [a["state"] for a in item["evidence"]["adjustments"]] == ["VERIFIED_IN_LEDGER", "IDENTIFIED",
                                                                     "IN_TAX_WORKPAPER"]

    # the next export shows aje_2 too: every book adjustment is in the ledger, the item is SATISFIED
    s3 = bk.snapshot(BASE + entry("J-A1", [("6200 Office", "300.00", ""), ("2100 Payable", "", "300.00")],
                                  f"CPA AJE 1 {req1['token']}")
                     + entry("J-A2", [("6100 Fees", "50.00", ""), ("1000 Bank", "", "50.00")],
                             f"Bank fees {req2['token']}"))
    cmp3 = i.ok(bk.owner, "ledger_compare", company_id=bk.cid, new_snapshot_id=s3["snapshot_id"])
    assert [(d["entry_key"], d["explanation"]) for d in cmp3["differences"]] == [("G:J-A2", "CORRECTION_REQUEST")]
    item = checklist(cw)["CPA_ADJUSTMENTS"]
    assert (item["state"], item["detail"]) == ("SATISFIED", None)
    assert [a["state"] for a in item["evidence"]["adjustments"]] == ["VERIFIED_IN_LEDGER", "VERIFIED_IN_LEDGER",
                                                                     "IN_TAX_WORKPAPER"]
    # the list: of a period, or of the company; the audit names each adjustment
    assert len(i.ok(bk.owner, "cpa_adjustment_list", company_id=bk.cid)["adjustments"]) == 3
    assert i.ok(bk.owner, "cpa_adjustment_list", company_id=bk.cid, period_date="2025-06-15")["adjustments"] == []
    assert i.sql("SELECT action, count(*) FROM tfai_audit_event WHERE company_id = %s AND action LIKE 'CPA_ADJ%%' "
                 "GROUP BY action ORDER BY action", [bk.cid]) == [("CPA_ADJUSTMENT_IN_TAX_WORKPAPER", 1),
                                                                 ("CPA_ADJUSTMENT_RECORDED", 3)]
    # history is kept: no update or delete
    for t in ("tfai_cpa_adjustment", "tfai_cpa_adjustment_state"):
        with pytest.raises(Exception, match="E-IMMUTABLE"):
            i.sql(f"UPDATE {t} SET company_id = company_id WHERE company_id = %s", [bk.cid])
        with pytest.raises(Exception, match="E-IMMUTABLE"):
            i.sql(f"DELETE FROM {t} WHERE company_id = %s", [bk.cid])


@pytest.mark.req("LED-004")
def test_an_adjustment_needs_confirmed_complete_balanced_values_in_an_open_period(cw):
    i, bk = cw["inst"], cw["bk"]
    before = i.sql("SELECT count(*) FROM tfai_cpa_adjustment WHERE company_id = %s", [bk.cid])
    # a reading the user has not confirmed: the unconfirmed keys are named
    _, raw = pdf_reading(bk, [("aje_1.date", "2026-11-30"), ("aje_1.line.1.account_code", "6200 Office"),
                              ("aje_1.line.1.debit", "10.00"), ("aje_1.line.2.account_code", "1000 Bank"),
                              ("aje_1.line.2.credit", "10.00")], kind="OTHER", confirm=False, label="cpa-raw")
    res = record(cw, raw, locator="aje_1", kind="BOOK")
    assert (res["code"], res["field"]) == ("E-VALUE-UNCONFIRMED", "record_id"), res
    assert sorted(res["fields"]) == ["aje_1.date", "aje_1.line.1.account_code", "aje_1.line.1.debit",
                                     "aje_1.line.2.account_code", "aje_1.line.2.credit"]
    # confirmed readings with an unbalanced entry, a finalized year, a date of no period, a bad line
    _, rec = pdf_reading(bk, [("aje_4.date", "2026-11-30"), ("aje_4.line.1.account_code", "6200 Office"),
                              ("aje_4.line.1.debit", "100.00"), ("aje_4.line.2.account_code", "1000 Bank"),
                              ("aje_4.line.2.credit", "90.00"),
                              ("aje_5.date", "2025-12-31"), ("aje_5.line.1.account_code", "6200 Office"),
                              ("aje_5.line.1.debit", "10.00"), ("aje_5.line.2.account_code", "1000 Bank"),
                              ("aje_5.line.2.credit", "10.00"),
                              ("aje_6.date", "2031-01-31"), ("aje_6.line.1.account_code", "6200 Office"),
                              ("aje_6.line.1.debit", "10.00"), ("aje_6.line.2.account_code", "1000 Bank"),
                              ("aje_6.line.2.credit", "10.00"),
                              ("aje_7.date", "2026-11-30"), ("aje_7.line.1.account_code", "6200 Office"),
                              ("aje_7.line.1.debit", "10.00"), ("aje_7.line.1.credit", "10.00"),
                              ("aje_8.date", "2026-11-30"), ("aje_8.amount", "75.00"),
                              ("aje_8.description", "Synthetic tax-only")], kind="OTHER", label="cpa-more")
    res = record(cw, rec, locator="aje_4", kind="BOOK")
    assert (res["code"], res["field"], res["rule"]) == ("E-INPUT", "locator", "BALANCED"), res
    # R-104: a closed year takes no entry of anybody (a filed one does, tests/test_year_identity.py)
    i.sql("INSERT INTO tfai_year_lock (company_id, year_start, year_end, act, proof, acted_by_id, acted_at) VALUES (%s, '2025-01-01', '2025-12-31', 'LOCK', '{}', (SELECT min(id) FROM auth_user), now())", [bk.cid])
    assert record(cw, rec, locator="aje_5", kind="BOOK")["code"] == "E-YEAR-LOCKED"
    i.sql("DELETE FROM tfai_year_lock WHERE company_id = %s", [bk.cid])
    assert record(cw, rec, locator="aje_6", kind="BOOK")["code"] == "E-PERIOD-NONE"
    res = record(cw, rec, locator="aje_7", kind="BOOK")
    assert (res["code"], res["field"]) == ("E-INPUT", "aje_7.line.1"), res
    # values that are not there: named
    res = record(cw, rec, locator="aje_9", kind="BOOK")
    assert (res["code"], res["field"], res["fields"]) == (
        "E-INPUT-MISSING", "locator", ["aje_9.date", "aje_9.line.1.account_code"]), res
    res = record(cw, rec, locator="aje_4", kind="TAX_ONLY", workpaper_id=cw["wp"])
    assert (res["code"], res["fields"]) == ("E-INPUT-MISSING", ["aje_4.amount", "aje_4.description"]), res
    # the input: kind, locator, the workpaper of a tax-only one (in its period) and never of a book one
    for bad in ({"kind": "OTHER"}, {"kind": None}):
        res = record(cw, rec, locator="aje_8", **bad)
        assert (res["code"], res["field"]) == ("E-INPUT", "kind"), (bad, res)
    for bad in ("AJE_8", "aje.8", "", "x" * 41):
        res = record(cw, rec, locator=bad, kind="BOOK")
        assert (res["code"], res["field"]) == ("E-INPUT", "locator"), (bad, res)
    res = record(cw, rec, locator="aje_8", kind="TAX_ONLY")
    assert (res["code"], res["field"]) == ("E-INPUT-MISSING", "workpaper_id"), res
    res = record(cw, rec, locator="aje_8", kind="TAX_ONLY", workpaper_id=str(uuid.uuid4()))
    assert (res["code"], res["field"]) == ("E-NOT-FOUND", "workpaper_id"), res
    half = i.ok(bk.owner, "workpaper_create", company_id=bk.cid, template_id="GENERIC_DRAFT_V1",
                title="Synthetic first half", period_start="2026-01-01", period_end="2026-06-30")["workpaper_id"]
    res = record(cw, rec, locator="aje_8", kind="TAX_ONLY", workpaper_id=half)
    assert (res["code"], res["field"], res["rule"]) == ("E-INPUT", "workpaper_id", "PERIOD"), res
    res = record(cw, rec, locator="aje_4", kind="BOOK", workpaper_id=cw["wp"])
    assert (res["code"], res["field"]) == ("E-INPUT", "workpaper_id"), res
    res = record(cw, rec, locator="aje_4", kind="BOOK", target_entry_key="J-1")
    assert (res["code"], res["field"]) == ("E-INPUT", "target_entry_key"), res
    assert record(cw, {"record_id": str(uuid.uuid4())}, locator="aje_4", kind="BOOK")["code"] == "E-NOT-FOUND"
    # nothing was recorded, no request, no workpaper line
    assert i.sql("SELECT count(*) FROM tfai_cpa_adjustment WHERE company_id = %s", [bk.cid]) == before
    assert i.sql("SELECT count(*) FROM tfai_workpaper_line WHERE workpaper_id = %s", [half]) == [(0,)]
    # another company's user sees nothing of this company
    other = Books(i, "LX")
    assert i.code(other.owner, "cpa_adjustment_list", company_id=bk.cid) != "OK"


# ---------------------------------------------------------------- CLS-001 the ledger items of the year
@pytest.mark.req("CLS-001")
def test_the_year_end_aging_items_come_from_the_ledger_exports(cw):
    i, bk = cw["inst"], cw["bk"]
    yr = checklist(cw)
    for k in ("AR_AGING", "AP_AGING"):
        assert (yr[k]["state"], yr[k]["detail"], yr[k]["delivered_by"], yr[k]["required_for"]) == (
            "UNSATISFIED", "MISSING", None, "CPA_PACKAGE_READY"), k
        assert yr[k]["evidence"]["as_of"] == "2026-12-31"
    # the company has no supplier balances: the user marks the year's AP aging NOT_APPLICABLE with a reason
    i.dok(bk.owner, "expected_document_mark", company_id=bk.cid, period_date="2026-06-15", kind="AP_AGING",
         slot_start="2026-01-01", reason="No suppliers on account in 2026")
    yr = checklist(cw)
    assert (yr["AP_AGING"]["state"], yr["AP_AGING"]["detail"]) == ("NOT_APPLICABLE", None)
    assert (yr["AR_AGING"]["state"], yr["AR_AGING"]["detail"]) == ("UNSATISFIED", "MISSING")
    # 2025: the AR aging as of its year end is received
    src = i.register(bk.usr, bk.cid, AR.encode(), f"ar-{uuid.uuid4().hex[:8]}.csv", "text/csv", kind="LEDGER_SNAPSHOT")
    i.ok(bk.owner, "ledger_report_import", company_id=bk.cid, source_id=src, kind="AR_AGING", columns=AGING_COLS)
    y25 = checklist(cw, "2025-06-15")
    assert (y25["AR_AGING"]["state"], y25["AR_AGING"]["detail"]) == ("SATISFIED", None)
    assert y25["AR_AGING"]["evidence"]["as_of"] == "2025-12-31"
    assert (y25["AP_AGING"]["state"], y25["AP_AGING"]["detail"]) == ("UNSATISFIED", "MISSING")
    assert (y25["CPA_ADJUSTMENTS"]["state"], y25["CPA_ADJUSTMENTS"]["detail"]) == ("UNSATISFIED", "NONE_RECORDED")


@pytest.mark.req("LED-004")
@pytest.mark.req("CLS-001")
def test_a_year_without_adjustments_is_declared_and_a_withdrawn_or_cancelled_one_is_never_complete(cw):
    """R1B-REV-009: the CPA_ADJUSTMENTS item is SATISFIED only by every book adjustment verified in the ledger, or by
    the user's declaration that the year has none (with evidence); an adjustment is withdrawn only with a reason and
    evidence; a cancelled correction request leaves its adjustment open (REQUEST_CANCELLED), never complete. Each of
    these is the user's decision: over MCP it awaits the confirmation in the web app."""
    i = cw["inst"]
    bk = Books(i, "LW")
    accept_settings(bk)
    w = {"inst": i, "bk": bk}
    _, rec = pdf_reading(bk, AJE_1 + AJE_2, kind="OTHER", label="cpa-report-w")
    w["rec"] = rec
    item = checklist(w)["CPA_ADJUSTMENTS"]
    assert (item["state"], item["detail"]) == ("UNSATISFIED", "NONE_RECORDED"), item
    basis = {"reason": "The CPA confirmed no adjustment for 2026", "evidence": "CPA email of 2027-02-01"}
    # over MCP: pending, nothing declared
    pend = i.ok(bk.owner, "cpa_adjustment_record", company_id=bk.cid, action="DECLARE_NONE", period_date="2026-06-15",
                **basis)
    assert (pend["outcome"], pend["state"]) == ("AWAITING_USER_CONFIRMATION", "PENDING"), pend
    assert i.sql("SELECT count(*) FROM tfai_cpa_none WHERE company_id = %s", [bk.cid]) == [(0,)]
    for bad, field in (({"reason": "x"}, "reason"), ({"evidence": ""}, "evidence")):
        res = record(w, action="DECLARE_NONE", period_date="2026-06-15", **{**basis, **bad})
        assert (res["ok"], res["field"]) == (False, field), res
    none = record(w, action="DECLARE_NONE", period_date="2026-06-15", **basis)
    assert (none["outcome"], none["period"], none["none_declared"]["version_no"]) == ("DECLARED", "FY2026-12-31", 1)
    item = checklist(w)["CPA_ADJUSTMENTS"]
    assert item["state"] == "SATISFIED" and item["evidence"]["none_declared"]["evidence"] == basis["evidence"], item

    # an adjustment recorded later reopens the item; the declaration is then refused
    a1 = record(w, locator="aje_1", kind="BOOK")
    a2 = record(w, locator="aje_2", kind="BOOK")
    assert a1["state"] == a2["state"] == "IDENTIFIED"
    assert checklist(w)["CPA_ADJUSTMENTS"]["state"] == "UNSATISFIED"
    res = record(w, action="DECLARE_NONE", period_date="2026-06-15", **basis)
    assert (res["code"], res["rule"]) == ("E-STATE-TRANSITION", "ADJUSTMENTS_RECORDED"), res

    # aje_2's correction request is cancelled: the adjustment is REQUEST_CANCELLED, the item stays UNSATISFIED
    i.dok(bk.owner, "ledger_change_request", company_id=bk.cid, action="CANCEL",
          request_id=a2["correction"]["request_id"], reason="Entered by mistake")
    adj = {a["locator"]: a for a in i.ok(bk.owner, "cpa_adjustment_list", company_id=bk.cid)["adjustments"]}
    assert adj["aje_2"]["state"] == "REQUEST_CANCELLED"
    item = checklist(w)["CPA_ADJUSTMENTS"]
    assert (item["state"], item["detail"]) == ("UNSATISFIED", "REQUEST_CANCELLED"), item

    # withdrawal: a reason and evidence; aje_1's live request is cancelled with it; aje_2 is withdrawn too
    res = record(w, action="WITHDRAW", adjustment_id=a1["adjustment_id"], reason="Withdrawn by the CPA")
    assert (res["ok"], res["code"], res["field"]) == (False, "E-INPUT-MISSING", "evidence"), res
    wd = record(w, action="WITHDRAW", adjustment_id=a1["adjustment_id"], reason="Withdrawn by the CPA",
                evidence="CPA revised report of 2027-02-10")
    assert (wd["outcome"], wd["state"], wd["withdrawal"]["evidence"]) == (
        "WITHDRAWN", "WITHDRAWN", "CPA revised report of 2027-02-10"), wd
    assert states(w, a1["correction"]["request_id"]) == "CANCELLED"
    assert record(w, action="WITHDRAW", adjustment_id=a1["adjustment_id"], reason="Again",
                  evidence="Again")["code"] == "E-STATE-TRANSITION"
    record(w, action="WITHDRAW", adjustment_id=a2["adjustment_id"], reason="Not applicable",
           evidence="CPA revised report of 2027-02-10")
    # with every adjustment withdrawn the year needs the declaration again
    item = checklist(w)["CPA_ADJUSTMENTS"]
    assert item["state"] == "SATISFIED" and item["evidence"]["none_declared"]["version_no"] == 1, item
    assert record(w, action="DECLARE_NONE", period_date="2026-06-15", **basis)["none_declared"]["version_no"] == 2
    assert record(w, action="EXPLAIN")["code"] == "E-INPUT"


def states(w, rid):
    bk = w["bk"]
    return next(r for r in w["inst"].ok(bk.owner, "ledger_change_list", company_id=bk.cid)["requests"]
                if r["request_id"] == rid)["state"]


@pytest.mark.req("OPS-015")
def test_the_cpa_migration_is_reversible_until_an_adjustment_exists(cw, tmp_path_factory, bootstrapped):
    t = Inst("wp06er", tmp_path_factory.mktemp("wp06-cpa-rev")).install()

    def state(inst):
        return inst.sql("SELECT (SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                        "AND column_name = 'schema_head'), to_regclass('public.tfai_cpa_adjustment') IS NOT NULL, "
                        "(SELECT count(*) FROM tfai_tool WHERE name IN ('cpa_adjustment_record', 'cpa_adjustment_list')), "
                        "to_regprocedure('public.tfai_close_checklist_wp05(uuid, public.tfai_fiscal_period, date, date)') "
                        "IS NOT NULL, (SELECT count(*) FROM tfai_ledger_change_request)")[0]

    head = state(t)
    assert head == ("65", True, 2, True, 0)
    res = t.manage("migrate", "--database", "operator", "banking", "0017_wp06_change", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state(t) == ("31", False, 0, False, 0)
    res = t.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state(t) == head
    # with an adjustment recorded the reverse is refused and nothing changes
    before = state(cw["inst"])
    assert before[:4] == head[:4]
    res = cw["inst"].manage("migrate", "--database", "operator", "banking", "0017_wp06_change", check=False)
    assert res.returncode != 0 and "E-LEDGER-HISTORY" in res.stdout + res.stderr
    # the later increment's reverse ran first (head 32); this increment's objects and records are untouched
    assert state(cw["inst"]) == ("32",) + before[1:]
    res = cw["inst"].manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state(cw["inst"]) == before
