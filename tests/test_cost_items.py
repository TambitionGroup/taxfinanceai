# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 4 (TFAI-DEC-NEXT-003; TFAI-NVR-002 R-084, R-085; schema head 71): a cost of the home or the vehicle that is not among the
invoices is entered with its document and who paid it, and counts only after its review. The home, the bills and the ledger are those of
tests/test_wp17_costs.py. Synthetic data only."""
import pytest

from .test_wp03_dependency import val
from .test_wp05_supplier import doc
from .test_wp13_invoices import full, refused, run, web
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


@pytest.mark.req("OFC-002")
def test_one_document_counts_once_among_the_costs_and_with_the_invoices(cw):  # finding N1 of the review of step 4, on the side of the costs
    w, i, bk = cw, cw["inst"], cw["bk"]
    src = i.register(bk.usr, bk.cid, b"%PDF-1.4 a synthetic bill of two services", "broker april.pdf", "application/pdf")
    bill = dict(party="Example Broker", from_date="2026-04-01", to_date="2026-04-30", date="2026-04-05", tax="0", payer="COMPANY", source_id=src)
    a = web(w, "cost_item_enter", use="HOME_INSURANCE", total="120.00", **bill)["item"]
    assert web(w, "cost_item_review", item_id=a["item_id"], version_no=1, decision="ACCEPT")["state"] == "ACCEPTED"
    # another amount from the same document: it may be the second service on it or the same cost again, so it needs a reason
    b, c = (web(w, "cost_item_enter", use=use, total=total_, **bill)["item"] for use, total_ in (("OTHER_UTILITY", "70.00"), ("VEHICLE_COST", "9.00")))
    assert b["double"] and refused(w, "cost_item_review", item_id=b["item_id"], version_no=1, decision="ACCEPT") == ("E-INPUT-TEXT", "reason")
    assert web(w, "cost_item_review", item_id=b["item_id"], version_no=1, decision="ACCEPT", reason="The second service on the bill")["state"] == "ACCEPTED"
    held = {f"COST-{x['item_id'][:8].upper()}" for x in (a, b)}
    run(w, "EXPENSE")
    assert held <= {d["number"] for d in full(w, "EXPENSE")["documents"]}
    assert [total(w, use)["reviewed_total"] for use in ("HOME_INSURANCE", "OTHER_UTILITY")] == [12000, 7000]
    # the same file is read as an invoice and accepted: from then on it counts there, and only there
    copy, sha = i.sql("SELECT b.copy_file_id, s.blob_sha256 FROM tfai_custody_binding b JOIN tfai_source_record s ON s.id = b.source_id WHERE s.id = %s ORDER BY b.binding_no DESC LIMIT 1", [src])[0]
    rec = i.ok(bk.owner, "extraction_submit", company_id=bk.cid, source_id=src, copy_file_id=copy, host="claude", model="synthetic-model-1", observed_sha256=sha, classification={"kind": "BILL", "evidence": ["supplier header"]},
               values=[val(k, v, 10 + n) for n, (k, v) in enumerate(doc("Example Broker", "190.00", "2026-04-05", "EB-1", buyer="CO-INV Synthetic"))])
    i.ok(bk.owner, "invoice_review", company_id=bk.cid, record_id=rec["record_id"], result="OK")
    web(w, "invoice_mark", source_id=src, mark="ACCEPTED", reason="Compared with the paper")
    got = {d["number"]: d["value"] for d in full(w, "EXPENSE")["documents"]}  # the press made the check of the year again
    assert got["EB-1"] == 19000 and not held & set(got), got
    assert not [use for use in ("HOME_INSURANCE", "OTHER_UTILITY") if (total(w, use) or {}).get("reviewed_total")]
    assert refused(w, "cost_item_review", item_id=c["item_id"], version_no=1, decision="ACCEPT", reason="The third service") == ("E-INPUT", "source_id")


@pytest.mark.req("OFC-002")
@pytest.mark.req("AP-010")
def test_a_cost_that_becomes_an_invoice_keeps_its_part_of_the_company(cw):  # limit 39 of step 4: nothing on the bill says that it is for the home
    w, i, bk = cw, cw["inst"], cw["bk"]
    copy_of = lambda src: i.sql("SELECT b.copy_file_id, s.blob_sha256 FROM tfai_custody_binding b JOIN tfai_source_record s ON s.id = b.source_id WHERE s.id = %s ORDER BY b.binding_no DESC LIMIT 1", [src])[0]  # noqa: E731

    def bill(n, total, review=True, invoiced=None, **said):
        src = i.register(bk.usr, bk.cid, f"%PDF-1.4 a synthetic yearly bill {n}".encode(), f"yearly {n}.pdf", "application/pdf")
        item = web(w, "cost_item_enter", source_id=src, use="HOME_INSURANCE", party="Quarry Mutual", from_date="2026-05-01", to_date="2026-05-31", date=f"2026-05-{10 + n}", total=total, tax="0", payer="OWNER", paid_by="Sam Example")["item"]
        if review:
            web(w, "cost_item_review", item_id=item["item_id"], version_no=1, decision="ACCEPT", reason="Another month of the same policy")
        copy, sha = copy_of(src)
        rec = i.ok(bk.owner, "extraction_submit", company_id=bk.cid, source_id=src, copy_file_id=copy, host="claude", model="synthetic-model-1", observed_sha256=sha, classification={"kind": "BILL", "evidence": ["supplier header"]},
                   values=[val(k, v, 10 + m) for m, (k, v) in enumerate(doc("Quarry Mutual", invoiced or total, f"2026-05-{10 + n}", f"QM-{n}", buyer="CO-INV Synthetic"))])
        i.ok(bk.owner, "invoice_review", company_id=bk.cid, record_id=rec["record_id"], result="OK", **said)
        return src

    found = lambda n: next(d for d in full(w, "EXPENSE")["documents"] if d["number"] == f"QM-{n}")  # noqa: E731
    kept = lambda d: (d["value"], float(d["share"]), d["use"], d["payment"])  # noqa: E731
    # reviewed, and the same amount: the invoice takes over the kind, the part and who paid, with one press and no reason
    a = bill(1, "240.00")
    shown = web(w, "invoice_documents", fiscal_year=Y, view="REVIEW", source_id=a)["review"]["invoice"]["entered_cost"]
    assert (shown["state"], float(shown["share"]), shown["payer"], shown["total"]) == ("ACCEPTED", 27.5, "OWNER", 24000)
    web(w, "invoice_mark", source_id=a, mark="ACCEPTED")
    assert kept(found(1)) == (24000, 27.5, "HOME_INSURANCE", "OWNER_PAID")
    # nobody reviewed the cost: the invoice takes nothing over from it, and a person says why
    b = bill(2, "230.00", review=False)
    assert refused(w, "invoice_mark", source_id=b, mark="ACCEPTED")[1] == "reason"
    web(w, "invoice_mark", source_id=b, mark="ACCEPTED", reason="Bought for the shop, not for the home")
    assert kept(found(2))[:2] == (23000, 100.0)
    # another amount than the reviewed cost: the part is kept, and the difference needs its reason
    c = bill(3, "220.00", invoiced="250.00")
    assert refused(w, "invoice_mark", source_id=c, mark="ACCEPTED")[1] == "reason"
    web(w, "invoice_mark", source_id=c, mark="ACCEPTED", reason="The first entry had the amount of last year")
    assert kept(found(3)) == (25000, 27.5, "HOME_INSURANCE", "OWNER_PAID")

    # finding F2 of the review of step 5: an AI takes the document of a reviewed cost for a private one. Private is a difference like any other, so it needs a reason
    def asks(**p):
        r = i.web_call(bk.owner, "invoice_mark", company_id=bk.cid, mark="ACCEPTED", **p)
        assert r["ok"] is False, r
        return r["code"], r["field"], [x["code"] for x in r["items"]]

    d = bill(4, "210.00", private_cost=True)
    assert asks(source_id=d, cost="PERSONAL") == ("E-INVOICE-REASON", "reason", ["COST_DIFFERS"])
    # a cost of the company: the part that was reviewed, with one press, also against the AI
    web(w, "invoice_mark", source_id=d, mark="ACCEPTED", cost="COMPANY")
    assert kept(found(4)) == (21000, 27.5, "HOME_INSURANCE", "OWNER_PAID")
    # private with a reason; and back again it is the reviewed part, not the whole amount
    web(w, "invoice_mark", source_id=d, mark="ACCEPTED", cost="PERSONAL", reason="It insures the cottage")
    assert kept(found(4))[:2] == (21000, 0.0)
    web(w, "invoice_mark", source_id=d, mark="ACCEPTED", cost="COMPANY", reason="It was the policy of the home after all")
    assert kept(found(4))[:2] == (21000, 27.5)
    # the same document taken for an invoice to a customer: the cost would be gone and the amount would count as income
    code, field, items = asks(source_id=bill(5, "200.00"), side="INCOME")
    assert (code, field) == ("E-INVOICE-REASON", "reason") and "COST_AS_INCOME" in items, items
