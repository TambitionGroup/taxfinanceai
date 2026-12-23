"""AT-058 in builder form (WP-05 increment G; FSD 1.0 Part B FU-17 tests; BNK-002, BNK-004, BNK-005, BNK-006, BNK-008,
BNK-009, BNK-010, BNK-011, BNK-013, BNK-014; TFAI-DEC-R1B-001).

One company, one month: two chequing accounts at two institutions whose last four digits are both 0042 (leading zero
kept), a savings account, a card and a USD account, against one journal export. The statement read by its
last four digits is never put on the wrong account; the run gives every result class (exact, reference, split,
transfer, tolerance with a bank fee, bank-only, ledger-only, timing); a USD card purchase uses the CAD settlement on the
statement, and a USD line without settlement evidence is never COMPLETE until evidence is recorded; a reclassification
needs a reason and makes the report STALE; the same inputs give the same run; the user's decisions bring the unexplained
difference to 0.00 and the report to COMPLETE. The full AT-058 is executed for acceptance in R1b (Owner QA run, part 1);
this file is builder evidence only. Synthetic data only."""
import uuid

import pytest

from .b19_world import Books
from .test_wp05_chain import csv_import, new_account
from .test_wp05_fx import CARD, USD_BANK, rows
from .test_wp05_match import CHQ, LEDGER, MARCH, SAV, by_line, cents, confirm_all, ledger_rows, memo_of, world

CLOSE = 1_000_000 + sum(cents(a) for _, _, a in MARCH)


def by_digits(bk, lines, **kw):
    """A CSV statement for March named only by the last four digits (and the institution, when given)."""
    body = "date,description,amount,ref\n" + "".join(f"{d},{t},{a},\n" for d, t, a in lines)
    src = bk.i.register(bk.usr, bk.cid, body.encode(), f"st-{uuid.uuid4().hex[:8]}.csv", "text/csv")
    return bk.i.call(bk.usr, "statement_import", company_id=bk.cid, source_id=src, mapping_id=bk.smap,
                     period_start="2026-03-01", period_end="2026-03-31", opening="10000.00",
                     closing=f"{CLOSE / 100:.2f}", **kw)


def statements(i, acct):
    return i.sql("SELECT count(*) FROM tfai_statement WHERE account_id = %s", [acct])[0][0]


@pytest.fixture(scope="module")
def gw(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "g")
    bk = Books(inst, "RG")
    chq = new_account(bk, "0042", name="Chequing 0042")
    twin = new_account(bk, "0042", institution="Other Synthetic Bank", name="Chequing other bank")
    save = new_account(bk, "7788", name="Savings")
    card = new_account(bk, "5511", kind="CARD", institution="Synthetic Card Co", name="Visa")
    usd = new_account(bk, "6622", currency="USD", name="USD account")
    snap = bk.snapshot(ledger_rows(LEDGER)
                       + rows(CARD, "C", [("2026-03-04", "-137.12", "Online store"), ("2026-03-09", "-12.40", "Cafe")])
                       + rows(USD_BANK, "U", [("2026-03-06", "-137.00", "US vendor")]))
    rules = {"tolerances": {"CAD": "2.50", "USD": "0.50"}, "materiality": "100.00", "fx_rates": [],
             "ledger_accounts": {chq: CHQ, save: SAV, card: CARD, usd: USD_BANK}}
    inst.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, rules=rules, reason="Synthetic AT-058 rules")
    yield {"inst": inst, "bk": bk, "chq": chq, "twin": twin, "save": save, "card": card, "usd": usd, "snap": snap}


def line_ids(i, st):
    return {t: str(x) for x, t in i.sql("SELECT id, description FROM tfai_txn_line WHERE statement_id = %s",
                                         [st["statement_id"]])}


@pytest.mark.req("BNK-002")
@pytest.mark.req("BNK-004")
def test_at058_a_statement_named_by_its_last_four_digits_is_never_put_on_the_wrong_account(gw):
    i, bk = gw["inst"], gw["bk"]
    # two active accounts end in 0042: the digits alone are ambiguous, nothing is imported
    amb = by_digits(bk, MARCH, account_last4="0042")
    assert (amb.get("ok"), amb.get("code"), amb.get("field")) == (False, "E-ACCOUNT-AMBIGUOUS", "account_last4")
    assert (statements(i, gw["chq"]), statements(i, gw["twin"])) == (0, 0)
    # the leading zero counts: "42" is not four digits
    assert by_digits(bk, MARCH, account_last4="42").get("code") == "E-FIELD-RULE"
    # the digits with the institution name one account
    st = by_digits(bk, MARCH, account_last4="0042", institution="Synthetic Bank")
    assert st.get("ok") is True and st["balance_state"] == "BALANCED", st
    assert (statements(i, gw["chq"]), statements(i, gw["twin"])) == (1, 0)
    gw["march"] = line_ids(i, st)


@pytest.mark.req("BNK-005")
@pytest.mark.req("BNK-006")
@pytest.mark.req("BNK-008")
@pytest.mark.req("BNK-009")
@pytest.mark.req("BNK-010")
@pytest.mark.req("BNK-011")
@pytest.mark.req("BNK-014")
def test_at058_every_result_class_then_decisions_bring_the_difference_to_zero(gw):
    i, bk, chq, ids = gw["inst"], gw["bk"], gw["chq"], gw["march"]
    _, apr = csv_import(bk, chq, "2026-04-01", "2026-04-30", [("2026-04-03", "CHQ 104", "-100.00")],
                        f"{CLOSE / 100:.2f}", f"{(CLOSE - 10000) / 100:.2f}")
    _, sv = csv_import(bk, gw["save"], "2026-03-01", "2026-03-31", [("2026-03-12", "FROM CHEQUING", "1500.00")],
                       "0.00", "1500.00")
    assert apr["balance_state"] == sv["balance_state"] == "BALANCED", (apr, sv)
    run = i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=chq, month="2026-03")
    assert (run["run_no"], run["ledger_account_code"], run["snapshot_id"]) == (1, CHQ, gw["snap"]["snapshot_id"])
    assert run["classes"] == {"MATCHED_EXACT": 2, "MATCHED_REFERENCE": 1, "MATCHED_SPLIT": 1, "MATCHED_TRANSFER": 1,
                              "MATCHED_TOLERANCE": 1, "BANK_ONLY": 3, "TIMING_DIFFERENCE": 1, "LEDGER_ONLY": 2}
    it = by_line(run)
    assert set(it) == set(ids.values())  # every line of the month in exactly one item
    tol = it[ids["SUPPLIER SERVICE"]]
    assert (tol["difference"], tol["reason_class"]) == ("-2.50", "BANK_FEE")
    led = {memo_of(i, x["ledger_rows"][0]["row_id"]): x for x in run["items"] if not x["lines"]}
    assert led["Cheque 104"]["class"] == "TIMING_DIFFERENCE"
    # the report: statement 12,073.40 against ledger 12,430.90; bank-only and timing items are explained, the
    # unconfirmed tolerance difference (-2.50) and the two ledger-only rows (+925.00) are not
    rep = i.ok(bk.usr, "reconciliation_report", company_id=bk.cid, account_id=chq, month="2026-03")
    assert (rep["statement"]["closing"], rep["ledger"]["balance"], rep["unexplained"], rep["state"]) == \
        ("12073.40", "12430.90", "922.50", "INCOMPLETE")
    assert {c["class"]: c["count"] for c in rep["classes"]} == run["classes"]
    assert rep["exportable_as_final"] is False
    # BNK-011: a reclassification needs a reason; with one it is a new version and the report is STALE
    fee = ids["MONTHLY FEE"]
    assert i.code(bk.owner, "line_classify", company_id=bk.cid, line_id=fee,
                  **{"class": "OPERATING_EXPENSE"}) == "E-INPUT-REASON"
    i.dok(bk.owner, "line_classify", company_id=bk.cid, line_id=fee, reason="Bank service charge",
         **{"class": "OPERATING_EXPENSE"})
    assert i.ok(bk.usr, "reconciliation_report", company_id=bk.cid, account_id=chq, month="2026-03")["state"] == "STALE"
    run2 = i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=chq, month="2026-03")
    assert (run2["run_no"], run2["classes"]) == (2, run["classes"])
    # BNK-009: the same inputs give the same run
    again = i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=chq, month="2026-03")
    assert (again["unchanged"], again["run_id"]) == (True, run2["run_id"])
    # the user confirms the tolerance match (bank fee) and gives each ledger-only row a disposition with a reason
    it2 = by_line(run2)
    i.dok(bk.owner, "match_resolve", company_id=bk.cid, item_id=it2[ids["SUPPLIER SERVICE"]]["item_id"],
         decision="CONFIRM")
    # R1B-REV-001: every match confirmed (passes 1, 2 and 4 in a batch) and every open item dispositioned
    confirm_all(bk, run2)
    for x in run2["items"]:
        if x["class"] in ("LEDGER_ONLY", "BANK_ONLY"):
            i.dok(bk.owner, "match_resolve", company_id=bk.cid, item_id=x["item_id"], decision="DISPOSITION",
                 reason="Booked in the ledger, not in this account: correction listed for the CPA",
                 evidence="Synthetic ledger review")
    rep = i.ok(bk.usr, "reconciliation_report", company_id=bk.cid, account_id=chq, month="2026-03")
    assert (rep["unexplained"], rep["state"], rep["run_id"]) == ("0.00", "COMPLETE", run2["run_id"]), rep["reasons"]


@pytest.mark.req("BNK-013")
def test_at058_a_usd_card_purchase_and_a_usd_line_without_then_with_settlement_evidence(gw):
    i, bk, card, usd = gw["inst"], gw["bk"], gw["card"], gw["usd"]
    _, cs = csv_import(bk, card, "2026-03-01", "2026-03-31",
                       [("2026-03-04", "ONLINE STORE USD 100.00", "-137.12"), ("2026-03-09", "LOCAL CAFE", "-12.40")],
                       "0.00", "149.52")
    _, us = csv_import(bk, usd, "2026-03-01", "2026-03-31", [("2026-03-06", "US VENDOR", "-100.00")],
                       "1000.00", "900.00")
    assert cs["balance_state"] == us["balance_state"] == "BALANCED", (cs, us)
    cl, ul = line_ids(i, cs), line_ids(i, us)
    run = i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=card, month="2026-03")
    store = by_line(run)[cl["ONLINE STORE USD 100.00"]]
    assert (store["class"], store["currency"], store["evidence"]["fx"][0]["basis"]) == \
        ("MATCHED_EXACT", "CAD", "STATEMENT_SETTLEMENT")
    confirm_all(bk, run)
    assert i.ok(bk.usr, "reconciliation_report", company_id=bk.cid, account_id=card, month="2026-03")["state"] == \
        "COMPLETE"
    # no settlement evidence and no rate rule: bank-only in USD, FX_UNSUPPORTED, never COMPLETE
    run = i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=usd, month="2026-03")
    assert (by_line(run)[ul["US VENDOR"]]["class"], by_line(run)[ul["US VENDOR"]]["currency"]) == ("BANK_ONLY", "USD")
    assert i.sql("SELECT risk, status FROM tfai_exception WHERE subject_type = 'TXN_LINE' AND subject_id = %s "
                 "AND code = 'FX_UNSUPPORTED'", [ul["US VENDOR"]]) == [("MEDIUM", "OPEN")]
    rep = i.ok(bk.usr, "reconciliation_report", company_id=bk.cid, account_id=usd, month="2026-03")
    assert rep["state"] == "INCOMPLETE" and "FX_UNVALUED_LINES" in rep["reasons"]
    # the bank's CAD debit recorded as settlement evidence: matched, and COMPLETE
    i.dok(bk.usr, "line_fx_record", company_id=bk.cid, line_id=ul["US VENDOR"], functional_amount="137.00",
         reason="CAD settlement of the USD payment", evidence="Chequing statement March, CAD debit 137.00")
    run = i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=usd, month="2026-03")
    assert (by_line(run)[ul["US VENDOR"]]["class"], by_line(run)[ul["US VENDOR"]]["bank"]) == \
        ("MATCHED_EXACT", "-137.00")
    confirm_all(bk, run)
    rep = i.ok(bk.usr, "reconciliation_report", company_id=bk.cid, account_id=usd, month="2026-03")
    assert (rep["state"], rep["unexplained"]) == ("COMPLETE", "0.00")
