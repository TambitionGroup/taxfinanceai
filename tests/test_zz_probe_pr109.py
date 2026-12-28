# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Probe of the independent review of PR #109, round 1. NEVER MERGED. The first two tests assert what the reviewer suspects: a test that
passes confirms the suspicion, a test that fails disproves it. The third asserts that the way back is exact. Invented data only."""
from datetime import datetime, timezone

import pytest

from .step5_world import company
from .test_invoice_review import another, bought, made, page, state
from .test_t2_draft import CASES, COA, EASY, GIFI, books
from .test_wp02_intake import at
from .test_wp05_match import world
from .test_wp15_registers import put
from .test_wp16_cpa import calc, sheets
from .test_wui_folders import _functions, _head


@pytest.mark.parametrize("unknown", ["4000", "5200"])
def test_probe_an_account_of_unknown_kind_still_shows_totals_and_tax(tmp_path_factory, bootstrapped, unknown):
    w = company(tmp_path_factory, "t2p" + unknown, (), None, None, coa=[(a, n, "Other" if a == unknown else t) for a, n, t in COA],
                codes={k: v for k, v in GIFI.items() if k != unknown}, name="UNK", **{"F-016": "2020-01-15"})
    at(w["inst"], datetime(2028, 3, 10, 15, tzinfo=timezone.utc))
    books(w, "2026-12-31", CASES["PROFIT"][0])
    put(w, "TAX_YEAR", year_end="2026-12-31", **EASY)
    r = calc(w, 2026)
    tax = {x["code"]: x["amount"] for x in r["tax"]}
    s = sheets(w, "T2_DRAFT", 2026)
    lines125 = {x[1]: x[3] for x in s["Schedule 125"] if x[0] in ("Total", "In no total")}
    seen = {"state": r["state"], "revenue": r["totals"]["revenue"], "expenses": r["totals"]["expenses"], "net": r["totals"]["net"], "line300": tax.get("300"),
            "line770": tax.get("770"), "asks": sorted(q["code"] for q in r["questions"]), "sheet125": lines125, "status": [x for x in s["Tax status"] if x[0] == "Tax of the year"]}
    print("PROBE T2", unknown, seen)
    # the right figures, with the account known: revenue 150000.00, expenses 32000.00, line 300 120000.00, line 770 14035.07 (tests/test_t2_draft.py)
    got = (r["state"], r["totals"]["revenue"], r["totals"]["expenses"], r["totals"]["net"], tax["300"], lines125["8299"], lines125["9368"], seen["status"][0][1])
    if unknown == "4000":
        assert got == ("CALCULATED", 0, 3200000, -3200000, -3000000, 0, 3200000, "CALCULATED") and tax["770"] == 0, seen
    else:
        assert got == ("CALCULATED", 15000000, 400000, 14600000, 14800000, 15000000, 400000, "CALCULATED") and tax["770"] > 1403507, seen


def test_probe_an_invoice_the_ai_doubted_is_in_the_clear_list_and_is_accepted(tmp_path_factory, bootstrapped):
    base = made(tmp_path_factory, "prbp", accept=False)
    w = another(base, "PTS", "Points Test Inc.")
    src, rid, said = bought(w, "Synthetic Supplier P", "10.00", "2025-07-01", number="P-1", gst=None, buyer="Points Test Inc.",
                            points=[{"field": "total", "reason": "The total is hard to read"}])
    stored = w["inst"].sql("SELECT result, jsonb_array_length(points) FROM tfai_invoice_review WHERE source_id = %s AND actor = 'AI' ORDER BY id DESC LIMIT 1", [src])
    r = page(w, filter="CLEAR")
    shown = [x["source_id"] for x in r.get("clear", [])]
    got = w["inst"].web_call(w["bk"].owner, "invoice_mark", company_id=w["bk"].cid, mark="ACCEPTED", invoices=[{"source_id": src, "record_id": rid}])
    seen = {"ai": said.get("result"), "stored": stored, "in_list": src in shown, "keys": sorted(r["clear"][0]) if r.get("clear") else [], "answer": got, "state": state(w, src)}
    print("PROBE LIST", seen)
    assert src in shown and got.get("accepted") == 1 and stored[0][1] == 1, seen


def test_probe_the_way_back_to_head_79_is_exact(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "prbback")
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
