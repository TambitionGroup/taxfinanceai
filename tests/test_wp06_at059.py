"""AT-059 in builder form (WP-06, FSD 1.0 Part B FU-18 §21; LED-002, LED-004, LED-005, LED-006, LED-008, LED-009,
YIN-007; TFAI-DEC-R1B-001): the external ledger correction loop on one synthetic company.

March: the bank statement shows a customer deposit of 800.00 (INV-4200) that the ledger export does not have. The
reconciliation finds it (BANK_ONLY); the user asks for the exact entry (Chequing 800.00 against Revenue) and gets a
memo token. The next ledger export carries the entry with the token, and also a rent amount someone changed directly
in the ledger: the request is VERIFIED_IN_LEDGER, the reconciliation item is dispositioned with the comparison as its
evidence, the rent change is an UNEXPECTED_LEDGER_CHANGE naming its accounts, amount and both exports. The same export
imported again adds no difference. The CPA's report has one book adjustment (accrued office supplies, verified by the
export after it) and one tax-only adjustment (half of meals, a line of the tax workpaper, never booked). Accounts the
chart of accounts does not hold are refused (E-ACCOUNT-UNMAPPED, nothing created). Every ledger figure on the way shows
its export's as-of, age and coverage (LED-006).

The FULL scenario is executed for acceptance in the Owner QA run at the end of R1b part 1; this test is builder
evidence only. Synthetic data only."""
import re
import uuid

import pytest

from .test_wp03_dependency import activate_template, workpaper
from .test_wp05_chain import csv_import, pdf_reading
from .test_wp05_match import CHQ, world
from .b19_world import Books
from .test_wp06_coa import import_chart
from .test_wp06_cpa import AJE_1, AJE_3, accept_settings

REV, OFFICE, PAYABLE, RENT = "4000 Revenue", "6200 Office", "2100 Payable", "6300 Rent"
CHART = [("1010", "Chequing", "Cash and Bank", "Active", "1001"), ("4000", "Revenue", "Revenue", "Active", "8000"),
         ("6200", "Office", "Expense", "Active", "8810"), ("6300", "Rent", "Expense", "Active", "8910"),
         ("2100", "Payable", "Liability", "Active", "2620"), ("3000", "Opening equity", "Equity", "Active", "3600")]
MARCH = [("2026-03-05", "DEPOSIT INV-4200", "800.00"), ("2026-03-12", "RENT MARCH", "-500.00")]


def entry(journal, day, lines, memo):
    return [(f"E-{journal}", journal, day, acct, dr, cr, memo if n == 0 else "Contra")
            for n, (acct, dr, cr) in enumerate(lines)]


OPENING = entry("J-0", "2026-01-01", [(CHQ, "4480.00", ""), ("3000 Opening equity", "", "4480.00")], "Opening balance")


def rent(amount="500.00"):
    return entry("J-1", "2026-03-12", [(RENT, amount, ""), (CHQ, "", amount)], "Rent")


@pytest.fixture(scope="module")
def aw(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "6g")
    bk = Books(inst, "LG")
    accept_settings(bk)
    activate_template(bk)
    wp = workpaper(bk, "Synthetic 2026 tax")
    import_chart({"inst": inst, "bk": bk}, CHART, "2026-03-31")
    _, mar = csv_import(bk, bk.acct, "2026-03-01", "2026-03-31", MARCH, "4480.00", "4780.00")
    assert mar["balance_state"] == "BALANCED", mar
    s1 = bk.snapshot(OPENING + rent())
    inst.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, reason="Synthetic reconciliation rules",
            rules={"tolerances": {}, "materiality": "100.00", "ledger_accounts": {bk.acct: CHQ}, "fx_rates": []})
    yield {"inst": inst, "bk": bk, "wp": wp, "s1": s1}


def basis_ok(b, snapshot_id=None):
    assert {"as_of", "age_days", "coverage"} <= set(b) and isinstance(b["age_days"], int), b
    assert b["coverage"]["to"] and b["coverage"]["basis"], b
    if snapshot_id:
        assert b["snapshot_id"] == snapshot_id, b


@pytest.mark.req("LED-002")
@pytest.mark.req("LED-004")
@pytest.mark.req("LED-005")
@pytest.mark.req("LED-006")
@pytest.mark.req("LED-008")
@pytest.mark.req("LED-009")
@pytest.mark.req("YIN-007")
def test_at059_the_ledger_correction_loop_to_verified_in_ledger(aw):
    i, bk, s1 = aw["inst"], aw["bk"], aw["s1"]
    # 1. the reconciliation finds the missing revenue
    i.ok(bk.owner, "reconciliation_run", company_id=bk.cid, account_id=bk.acct, month="2026-03")
    rep = i.ok(bk.owner, "reconciliation_report", company_id=bk.cid, account_id=bk.acct, month="2026-03")
    basis_ok(rep["ledger"]["ledger_basis"], s1["snapshot_id"])
    item = next(x for x in rep["items"] if x["class"] == "BANK_ONLY")
    assert (item["bank"], item["ledger"]) == ("800.00", "0.00"), item

    # 2. accounts outside the chart of accounts are refused, nothing created
    n = i.sql("SELECT count(*) FROM tfai_ledger_change_request WHERE company_id = %s", [bk.cid])
    res = i.call(bk.owner, "ledger_change_request", company_id=bk.cid, action="CREATE", origin_item_id=item["item_id"],
                 entry_date="2026-03-05", reason="Deposit of INV-4200 not recorded",
                 lines=[{"account": CHQ, "side": "DEBIT", "amount": "800.00"},
                        {"account": "4999 Other income", "side": "CREDIT", "amount": "800.00"}])
    assert (res["ok"], res["code"], res["fields"]) == (False, "E-ACCOUNT-UNMAPPED", ["4999 Other income"]), res
    assert i.sql("SELECT count(*) FROM tfai_ledger_change_request WHERE company_id = %s", [bk.cid]) == n
    res = i.call(bk.usr, "proposal_create", company_id=bk.cid, kind="EXPENSE",
                 content={"entry_date": "2026-03-20", "memo": "Synthetic draft",
                          "lines": [{"account": "5999 Unknown", "side": "DEBIT", "amount": "10.00", "currency": "CAD"},
                                    {"account": CHQ, "side": "CREDIT", "amount": "10.00", "currency": "CAD"}]})
    assert (res["ok"], res["code"]) == (False, "E-ACCOUNT-UNMAPPED"), res

    # 3. the correction request: the exact entry and a memo token
    req = i.ok(bk.owner, "ledger_change_request", company_id=bk.cid, action="CREATE", origin_item_id=item["item_id"],
               entry_date="2026-03-05", reason="Deposit of INV-4200 not recorded",
               lines=[{"account": CHQ, "side": "DEBIT", "amount": "800.00"},
                      {"account": REV, "side": "CREDIT", "amount": "800.00"}])
    token = req["token"]
    assert re.fullmatch(r"TFAI-[A-Z]{8}", token) and req["state"] == "INSTRUCTED"
    assert req["instructions"]["action"] == "ADD_ENTRY"

    # 4. the next export: the entry with the token, and a rent amount changed directly in the ledger
    fixed = entry("J-2", "2026-03-05", [(CHQ, "800.00", ""), (REV, "", "800.00")], f"Deposit INV-4200 {token}")
    src2, data2 = bk.snapshot_source(OPENING + rent("550.00") + fixed)
    s2 = bk.snapshot(src=src2)
    cmp = i.ok(bk.owner, "ledger_compare", company_id=bk.cid, new_snapshot_id=s2["snapshot_id"])
    basis_ok(cmp["old_snapshot"]["ledger_basis"], s1["snapshot_id"])
    basis_ok(cmp["new_snapshot"]["ledger_basis"], s2["snapshot_id"])
    d = {x["entry_key"]: x for x in cmp["differences"]}
    assert (d["G:J-2"]["change"], d["G:J-2"]["explanation"], d["G:J-2"]["correction"]["state"]) == (
        "ADDED", "CORRECTION_REQUEST", "VERIFIED_IN_LEDGER"), d["G:J-2"]
    direct = d["G:J-1"]
    assert (direct["change"], direct["explanation"], direct["amount"], direct["fields"]) == (
        "CHANGED", "UNEXPECTED", "50.00", ["amount"]), direct
    exc = i.sql("SELECT risk, status, evidence_refs FROM tfai_exception WHERE id = %s", [direct["exception_id"]])[0]
    assert (exc[0], exc[1]) == ("MEDIUM", "OPEN")
    assert (exc[2]["old_snapshot_id"], exc[2]["snapshot_id"], exc[2]["accounts"], exc[2]["amount_minor"]) == (
        s1["snapshot_id"], s2["snapshot_id"], [CHQ, RENT], 5000), exc[2]
    listed = next(r for r in i.ok(bk.owner, "ledger_change_list", company_id=bk.cid)["requests"]
                  if r["request_id"] == req["request_id"])
    assert listed["state"] == "VERIFIED_IN_LEDGER"
    basis_ok(listed["history"][-1]["ledger_basis"], s2["snapshot_id"])
    # the originating discrepancy is closed by the verified correction, with the comparison as evidence
    dec = i.sql("SELECT decision, reason, evidence FROM tfai_recon_decision WHERE company_id = %s AND item_id = %s "
                "ORDER BY decision_no", [bk.cid, item["item_id"]])
    assert dec == [("DISPOSITION", f"Corrected in the ledger: {token}",
                    f"ledger_compare {cmp['compare_id']} difference {d['G:J-2']['difference_id']}")], dec

    # 5. the same export imported again: no duplicate difference or exception
    n_exc = i.sql("SELECT count(*) FROM tfai_exception WHERE company_id = %s AND code = 'UNEXPECTED_LEDGER_CHANGE'",
                  [bk.cid])
    s3 = bk.snapshot(src=i.register(bk.owner, bk.cid, data2, "ledger-again.csv", "text/csv", kind="LEDGER_SNAPSHOT"))
    same = i.ok(bk.owner, "ledger_compare", company_id=bk.cid, new_snapshot_id=s3["snapshot_id"])
    assert same["differences"] == [] and same["old_snapshot"]["snapshot_id"] == s2["snapshot_id"]
    assert i.sql("SELECT count(*) FROM tfai_exception WHERE company_id = %s AND code = 'UNEXPECTED_LEDGER_CHANGE'",
                 [bk.cid]) == n_exc

    # 6. the CPA's adjustments: one book (a correction request, verified by the next export), one tax-only
    _, rec = pdf_reading(bk, AJE_1 + AJE_3, kind="OTHER", label="cpa-report")
    a1 = i.dok(bk.owner, "cpa_adjustment_record", company_id=bk.cid, record_id=rec["record_id"], locator="aje_1",
              kind="BOOK")
    a3 = i.dok(bk.owner, "cpa_adjustment_record", company_id=bk.cid, record_id=rec["record_id"], locator="aje_3",
              kind="TAX_ONLY", workpaper_id=aw["wp"])
    assert (a1["state"], a3["state"], a3["amount"]) == ("IDENTIFIED", "IN_TAX_WORKPAPER", "1200.00")
    aje = entry("J-3", "2026-11-30", [(OFFICE, "300.00", ""), (PAYABLE, "", "300.00")],
                f"Accrued office supplies {a1['correction']['token']}")
    s4 = bk.snapshot(OPENING + rent("550.00") + fixed + aje)
    c4 = i.ok(bk.owner, "ledger_compare", company_id=bk.cid, new_snapshot_id=s4["snapshot_id"])
    assert [(x["entry_key"], x["explanation"]) for x in c4["differences"]] == [("G:J-3", "CORRECTION_REQUEST")]
    adj = {a["locator"]: a for a in i.ok(bk.owner, "cpa_adjustment_list", company_id=bk.cid)["adjustments"]}
    assert (adj["aje_1"]["state"], adj["aje_3"]["state"]) == ("VERIFIED_IN_LEDGER", "IN_TAX_WORKPAPER")
    assert i.sql("SELECT count(*) FROM tfai_ledger_change_request WHERE company_id = %s AND origin_kind = "
                 "'CPA_ADJUSTMENT'", [bk.cid]) == [(1,)]  # the tax-only one is never booked
    # nothing was posted by TaxFinanceAI: every ledger change came from the user's exports
    assert i.sql("SELECT count(*) FROM tfai_posting_attestation WHERE company_id = %s", [bk.cid]) == [(0,)]
    assert uuid.UUID(a3["workpaper"]["line_id"])
