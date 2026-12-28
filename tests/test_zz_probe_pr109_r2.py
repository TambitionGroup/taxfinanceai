# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Probe of the independent review of PR #109, round 2. NEVER MERGED. Every test asserts what should hold, except the one named "other_day",
which asserts what the reviewer suspects. Invented data only."""
from datetime import datetime, timezone

import pytest

from .step5_world import company
from .test_invoice_review import another, bought, made, page, press, state
from .test_papers import c
from .test_t2_draft import CASES, COA, EASY, GIFI, books
from .test_wp02_intake import at
from .test_wp05_match import world
from .test_wp13_invoices import web
from .test_wp15_registers import put
from .test_wp16_cpa import calc, sheets
from .test_wui_folders import _functions, _head

FILED = (("GIFI", "8299", "150000.00"), ("GIFI", "3600", "118000.00"), ("GIFI", "3849", "118000.00"), ("S1", "500", "2000.00"), ("T2", "300", "120000.00"),
         ("T2", "700", "10800.00"), ("S7", "032", "0.00"))


def unknown_company(tmp_path_factory, label, unknown, end="2026-12-31"):
    w = company(tmp_path_factory, label, (), None, None, coa=[(a, n, "Other" if a == unknown else t) for a, n, t in COA],
                codes={k: v for k, v in GIFI.items() if k != unknown}, name="UNK", **{"F-016": "2020-01-15"})
    at(w["inst"], datetime(2028, 3, 10, 15, tzinfo=timezone.utc))
    books(w, end, CASES["PROFIT"][0])
    put(w, "TAX_YEAR", year_end="2026-12-31", **EASY)
    for form, code, amount in FILED:
        put(w, "TAX_LINE", year_end="2026-12-31", form=form, code=code, amount=amount, basis="FILED")
    return w


def compared(w):
    return {f"{x['form']} {x['code']}": (x["state"], x.get("calculated_minor")) for x in web(w, "tax_compare", fiscal_year=2026)["compared"]["lines"]}


def shown(w):
    r = calc(w, 2026)
    s = sheets(w, "T2_DRAFT", 2026)
    totals = {f"{k} {x[1]}": x[3] for k in ("Schedule 100", "Schedule 125") for x in s[k] if x[0] in ("Total", "Check") or x[1] == "3680"}
    return r, {"state": r["state"], "totals": r["totals"], "net_income": r.get("net_income"), "tax": [(x["code"], x["amount"]) for x in r["tax"]],
               "sheet_totals": totals, "sheet_tax": s["Tax"], "s1": {x[1]: x[3] for x in s["Schedule 1"]}, "compared": compared(w),
               "asks": sorted(q["code"] for q in r["questions"])}


@pytest.mark.parametrize("unknown", ["4000", "5200"])
def test_r2_no_figure_while_a_kind_is_unknown_and_all_figures_once_it_is_known(tmp_path_factory, bootstrapped, unknown):
    w = unknown_company(tmp_path_factory, "r2a" + unknown, unknown)
    r, seen = shown(w)
    print("PROBE B1", unknown, seen)
    assert seen["state"] == "CPA_CONFIRMATION_REQUIRED" and seen["net_income"] is None and seen["tax"] == [] and seen["sheet_tax"] == [], seen
    assert {k: v for k, v in r["totals"].items() if k != "unknown" and v is not None} == {}, seen
    assert set(seen["sheet_totals"].values()) == {None} and seen["s1"]["300"] is None and seen["s1"]["121"] is None, seen
    assert {k: v for k, v in seen["compared"].items() if v[1] is not None} == {}, seen
    web(w, "coa_gifi_set", codes=[{"account_code": unknown, "gifi_code": GIFI[unknown]}], reason="Synthetic code")
    r, seen = shown(w)
    print("PROBE B1 complete", unknown, seen)
    tax = dict(seen["tax"])
    assert (seen["state"], r["totals"]["revenue"], r["totals"]["expenses"], r["totals"]["net"], tax["300"], tax["770"]) == (
        "CALCULATED", c("150000"), c("32000"), c("118000"), c("120000"), c("14035.07")), seen
    assert {k: v[0] for k, v in seen["compared"].items() if k in ("GIFI 8299", "GIFI 3600", "GIFI 3849", "S1 500", "T2 300", "T2 700")} == {
        k: "EQUAL" for k in ("GIFI 8299", "GIFI 3600", "GIFI 3849", "S1 500", "T2 300", "T2 700")}, seen


def test_r2_other_day_still_shows_totals_without_the_unknown_account(tmp_path_factory, bootstrapped):
    w = unknown_company(tmp_path_factory, "r2d", "4000", end="2026-11-30")
    r, seen = shown(w)
    print("PROBE OTHER DAY", r["trial_balance"], seen)
    assert r["trial_balance"]["state"] == "TB_OTHER_DAY" and seen["totals"]["revenue"] == 0 and seen["sheet_totals"].get("Schedule 125 8299") == 0, seen


def test_r2_a_doubted_invoice_waits_for_a_person_and_a_person_can_still_accept_it(tmp_path_factory, bootstrapped):
    base = made(tmp_path_factory, "r2p", accept=False)
    w = another(base, "PTS", "Points Test Inc.")
    kw = {"gst": None, "buyer": "Points Test Inc."}
    doubt = bought(w, "Synthetic Supplier P", "10.00", "2025-07-01", number="P-1", points=[{"field": "total", "reason": "The total is hard to read"}], **kw)
    clean = bought(w, "Synthetic Supplier Q", "20.00", "2025-07-02", number="Q-1", **kw)
    ids = [x["source_id"] for x in page(w, filter="CLEAR")["clear"]]
    rows = {x["source_id"]: x["question"] for x in page(w)["rows"]}
    asked = page(w, filter="QUESTION")["invoice"].get("source_id")  # the filter picks this one; the rows stay all, the page filters them by the flag
    got = w["inst"].web_call(w["bk"].owner, "invoice_mark", company_id=w["bk"].cid, mark="ACCEPTED",
                             invoices=[{"source_id": x[0], "record_id": x[1]} for x in (doubt, clean)])
    seen = {"doubt": doubt[2]["result"], "list": ids, "rows": rows, "asked": asked, "answer": got}
    print("PROBE B2", seen)
    assert doubt[2]["result"] == "OK" and doubt[0] not in ids and clean[0] in ids, seen
    assert rows[doubt[0]] is True and rows[clean[0]] is False and asked == doubt[0], seen
    assert (got["accepted"], [x["code"] for x in got["left"]], state(w, doubt[0]), state(w, clean[0])) == (1, ["E-INVOICE-REASON"], "WAITING", "ACCEPTED"), seen
    press(w, doubt[0])
    assert state(w, doubt[0]) == "ACCEPTED"


def test_r2_the_way_back_to_head_79_is_exact(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "r2back")
    tools = lambda: inst.sql("SELECT name, md5(t::text) FROM tfai_tool t ORDER BY 1")  # noqa: E731
    inst.manage("migrate", "--database", "operator", "banking", "0054_invoice_review")
    inst.manage("migrate", "--database", "operator", "banking", "0065_real_reports")
    assert _head(inst) == 79
    forward = (_functions(inst), tools())
    inst.manage("migrate", "--database", "operator", "--noinput")
    assert _head(inst) == 80
    inst.manage("migrate", "--database", "operator", "banking", "0065_real_reports")
    assert _head(inst) == 79
    back = (_functions(inst), tools())
    differ = [sorted(set(a) ^ set(b)) for a, b in zip(forward, back)]
    assert forward == back, differ
