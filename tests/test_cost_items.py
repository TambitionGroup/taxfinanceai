# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 4 (TFAI-DEC-NEXT-003; TFAI-NVR-002 R-084, R-085; schema head 71): a cost of the home or the vehicle that is not among the
invoices is entered with its document and who paid it, and counts only after its review. The home, the bills and the ledger are those of
tests/test_wp17_costs.py. Synthetic data only."""
import pytest

from .test_wp13_invoices import refused, run, web
from .test_wp17_costs import CAR, HOME, Y, rented_home, uses

GAS = dict(use="GAS", party="Example Gas", from_date="2026-03-01", to_date="2026-03-31", date="2026-04-02", total="339.00", tax="39.00", payer="OWNER", paid_by="Sam Example")


@pytest.fixture(scope="module")
def cw(tmp_path_factory, bootstrapped):
    w = rented_home(tmp_path_factory, "citem")
    web(w, "office_set", **HOME)
    web(w, "vehicle_set", **CAR)
    run(w, "EXPENSE")
    return w


def costs(w):
    return web(w, "cost_list", fiscal_year=Y)


def total(w, use):
    return next(({k: t[k] for k in ("entered", "entered_total", "reviewed", "reviewed_total")} for t in costs(w)["totals"] if t["use"] == use), None)


@pytest.mark.req("OFC-002")
def test_entered_and_reviewed_costs_have_their_own_totals_and_only_reviewed_ones_count(cw):  # 10.6
    w, i, bk = cw, cw["inst"], cw["bk"]
    w["src"] = i.register(bk.usr, bk.cid, b"%PDF-1.4 a synthetic gas bill", "gas march.pdf", "application/pdf")
    r = web(w, "cost_item_enter", source_id=w["src"], **GAS)
    w["item"] = r["item"]
    assert (r["state"], r["item"]["state"], r["item"]["total"], r["item"]["paid_by"], float(r["item"]["share"])) == ("ENTERED", "ENTERED", 33900, "Sam Example", 27.5)
    assert web(w, "cost_item_enter", source_id=w["src"], item_id=r["item"]["item_id"], **GAS)["state"] == "UNCHANGED"
    assert total(w, "GAS") == {"entered": 1, "entered_total": 33900, "reviewed": 0, "reviewed_total": 0}
    run(w, "EXPENSE")
    assert not [k for k in uses(w) if k[0] == "GAS"]
    # an AI enters a cost only with its document, and never reviews one
    ai = lambda tool, **p: i.call(bk.owner, tool, company_id=bk.cid, **p)  # noqa: E731
    assert ai("cost_item_enter", **GAS)["field"] == "source_id"
    ref = dict(item_id=w["item"]["item_id"], version_no=w["item"]["version_no"])
    assert ai("cost_item_review", decision="ACCEPT", **ref)["code"] == "E-CONFIRM-PERSON"
    assert refused(w, "cost_item_review", decision="ACCEPT", **{**ref, "version_no": 9})[0] == "E-VALUE-CHANGED"
    assert web(w, "cost_item_review", decision="ACCEPT", **ref)["state"] == "ACCEPTED"
    assert total(w, "GAS") == {"entered": 0, "entered_total": 0, "reviewed": 1, "reviewed_total": 33900}
    # nor does it take back what a person accepted, by entering it anew
    assert ai("cost_item_enter", source_id=w["src"], item_id=ref["item_id"], **{**GAS, "total": "99.00"})["code"] == "E-CONFIRM-PERSON"
    assert total(w, "GAS") == {"entered": 0, "entered_total": 0, "reviewed": 1, "reviewed_total": 33900}
    # R-043: the document behind the cost can be opened from the list
    assert costs(w)["originals"][w["src"]]["name"] == "gas march.pdf"


@pytest.mark.req("OFC-009")
def test_a_cost_a_person_paid_is_owed_to_that_person_and_moves_no_bank_account(cw):  # 15.8
    w = cw
    run(w, "EXPENSE")
    d = next(x for (use, _), x in uses(w).items() if use == "GAS")
    assert (d["kind"], d["value"], float(d["share"]), d["payment"], d["ledger"]) == ("COST_ITEM", 33900, 27.5, "OWNER_PAID", "MISSING")
    e = web(w, "cost_entry", fiscal_year=Y, months=["2026-04"])["entries"][0]
    lines = {x["account"]: (x["side"], x["amount"]) for x in e["instructions"]["lines"]}
    assert lines["2400"][0] == "CREDIT" and "1010" not in lines and "2100" not in lines, lines
    # April: the rent, the electricity bill and this one; 27.5 % of 339.00 belongs to the company
    assert float(lines["5610"][1]) >= 82.50 and lines["5610"][0] == "DEBIT"


@pytest.mark.req("OFC-002")
def test_a_change_after_the_review_needs_a_new_review_and_a_double_a_reason(cw):
    w = cw
    ref = {"item_id": w["item"]["item_id"], "source_id": w["src"]}
    assert refused(w, "cost_item_enter", **{**GAS, "total": "349.00"}, **ref) == ("E-INPUT-TEXT", "reason")
    r = web(w, "cost_item_enter", **{**GAS, "total": "349.00"}, **ref, reason="The total was read wrong")
    assert r["state"] == "ENTERED" and r["item"]["version_no"] == 3
    run(w, "EXPENSE")
    assert not [k for k in uses(w) if k[0] == "GAS"]
    assert web(w, "cost_item_review", item_id=r["item"]["item_id"], version_no=3, decision="ACCEPT")["state"] == "ACCEPTED"
    # the same amount near the same day, on no document: accepted only with a reason, rejected only with a reason
    r = web(w, "cost_item_enter", **{**GAS, "total": "349.00", "date": "2026-04-03"})
    assert r["item"]["double"]
    ref = dict(item_id=r["item"]["item_id"], version_no=1)
    for decision in ("ACCEPT", "REJECT"):
        assert refused(w, "cost_item_review", decision=decision, **ref) == ("E-INPUT-TEXT", "reason")
    assert web(w, "cost_item_review", decision="REJECT", reason="It is the same bill", **ref)["state"] == "REJECTED"
    assert total(w, "GAS") == {"entered": 0, "entered_total": 0, "reviewed": 1, "reviewed_total": 34900}


@pytest.mark.req("OFC-002")
@pytest.mark.parametrize("over, field", [({"total": "0"}, "total"), ({"tax": "339.00"}, "tax"), ({"to_date": "2026-02-01"}, "to_date"), ({"paid_by": ""}, "paid_by"), ({"use": "FOOD"}, "use"), ({"party": ""}, "party")])
def test_a_wrong_field_is_refused_by_its_name(cw, over, field):
    assert refused(cw, "cost_item_enter", **{**GAS, **over})[1] == field
