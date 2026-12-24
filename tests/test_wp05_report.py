"""WP-05 increment E, K3: the reconciliation report and the close checklist's RECONCILIATION item (FSD 1.0 Part B
FU-17, Annex B §20; BNK-010, BNK-014; TFAI-DEC-R1B-001).

BNK-014: one month with statement closing 5,000.00 and ledger closing 5,020.00: a bank-only fee of 20.00, an
outstanding cheque of 100.00 (timing) and a deposit of 1,040.00 recorded in the ledger as 1,140.00. The report shows
an unexplained difference of 100.00 (the timing difference is never unexplained) and the reconciliation is not
complete; after the corrected ledger export the report is STALE until the rerun, which is COMPLETE at 0.00. The
correction request between them (LED-008) comes with WP-06. Synthetic data only."""
import json
import uuid

import pytest

from .b19_world import Books, Inst
from .test_wp05_chain import csv_import
from .test_wp05_match import CHQ, confirm_all, ledger_rows, world

MARCH = [("2026-03-05", "DEPOSIT INV-4100", "1040.00"), ("2026-03-12", "RENT MARCH", "-500.00"),
         ("2026-03-20", "SERVICE CHARGE", "-20.00")]
LEDGER = [("2026-01-01", "4480.00", "Opening balance"), ("2026-03-05", "1140.00", "Receipt INV-4100"),
          ("2026-03-12", "-500.00", "Rent"), ("2026-03-28", "-100.00", "Cheque 215")]


@pytest.fixture(scope="module")
def rw(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "e")
    bk = Books(inst, "RE")
    _, mar = csv_import(bk, bk.acct, "2026-03-01", "2026-03-31", MARCH, "4480.00", "5000.00")
    _, apr = csv_import(bk, bk.acct, "2026-04-01", "2026-04-30", [("2026-04-03", "CHQ 215", "-100.00")],
                        "5000.00", "4900.00")
    assert mar["balance_state"] == apr["balance_state"] == "BALANCED", (mar, apr)
    snap = bk.snapshot(ledger_rows(LEDGER))
    inst.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, reason="Synthetic reconciliation rules",
            rules={"tolerances": {}, "materiality": "100.00", "ledger_accounts": {bk.acct: CHQ}, "fx_rates": []})
    yield {"inst": inst, "bk": bk, "snap": snap}


def report(w, **kw):
    bk = w["bk"]
    return w["inst"].ok(bk.usr, "reconciliation_report", company_id=bk.cid, account_id=bk.acct, month="2026-03", **kw)


def close_item(w, start="2026-03-01", end="2026-03-31"):
    """The close checklist's RECONCILIATION item of the account for the dates, as WP-05 fills it."""
    bk = w["bk"]
    item = {"item": "RECONCILIATION", "account_id": bk.acct, "label": "Synthetic chequing", "required_for": "RECONCILED",
            "state": "NOT_YET_AVAILABLE", "detail": "RECONCILIATION_NOT_DELIVERED", "delivered_by": "WP-05",
            "evidence": {"account_kind": "CHEQUING", "exceptions": []}}
    return w["inst"].sql("SELECT tfai_recon_close_item(%s, %s::jsonb, %s, %s)",
                         [bk.cid, json.dumps(item), start, end])[0][0]


@pytest.mark.req("BNK-010")
def test_the_report_needs_a_run_and_valid_input(rw):
    i, bk = rw["inst"], rw["bk"]
    res = i.call(bk.usr, "reconciliation_report", company_id=bk.cid, account_id=bk.acct, month="2026-03")
    assert (res["ok"], res["code"], res["field"]) == (False, "E-RECON-NONE", "month")
    assert i.code(bk.usr, "reconciliation_report", company_id=bk.cid, account_id=bk.acct, month="2026-13") == "E-INPUT"
    assert i.code(bk.usr, "reconciliation_report", company_id=bk.cid, account_id=str(uuid.uuid4()),
                  month="2026-03") == "E-NOT-FOUND"
    assert i.code(bk.usr, "reconciliation_report", company_id=bk.cid, account_id=bk.acct, month="2026-03",
                  final=True) == "E-PARAM-UNKNOWN"
    item = close_item(rw)
    assert (item["state"], item["detail"], item["delivered_by"]) == ("UNSATISFIED", "NOT_RECONCILED", None)
    assert item["evidence"]["months"] == [{"month": "2026-03", "state": "NO_RUN", "run_id": None, "unexplained": None}]


@pytest.mark.req("BNK-010")
@pytest.mark.req("BNK-014")
def test_an_unexplained_difference_until_the_corrected_ledger_export(rw):
    i, bk = rw["inst"], rw["bk"]
    run = i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=bk.acct, month="2026-03")
    rep = report(rw)
    assert (rep["run_id"], rep["state"], rep["exportable_as_final"]) == (run["run_id"], "INCOMPLETE", False)
    assert (rep["statement"]["closing"], rep["ledger"]["balance"], rep["balance_difference"]) == \
        ("5000.00", "5020.00", "-20.00")
    assert (rep["ledger"]["snapshot_id"], rep["ledger"]["account_code"], rep["ledger"]["balance_state"]) == \
        (rw["snap"]["snapshot_id"], CHQ, "AVAILABLE")
    assert rep["ledger"]["as_of"] and isinstance(rep["ledger"]["age_days"], int)
    # the steps: matched, bank-only, timing, the match difference; 100.00 unexplained, the timing never
    classes = {(c["class"], c["count"], c["bank"], c["ledger"], c["difference"]) for c in rep["classes"]}
    assert classes == {("MATCHED_EXACT", 1, "-500.00", "-500.00", "0.00"),
                       ("BANK_ONLY", 1, "-20.00", "0.00", "-20.00"),
                       ("TIMING_DIFFERENCE", 1, "0.00", "-100.00", "100.00"),
                       ("MATCH_DIFFERENCE", 1, "1040.00", "1140.00", "-100.00")}
    assert [x["bank"] for x in rep["bank_only"]] == ["-20.00"]
    assert [x["ledger"] for x in rep["timing_differences"]] == ["-100.00"]
    assert [x["difference"] for x in rep["match_differences"]] == ["-100.00"]
    assert rep["ledger_only"] == [] and rep["correction_requests"] == []
    assert (rep["explained"], rep["unexplained"], rep["reasons"]) == \
        ("80.00", "-100.00", ["UNCONFIRMED_MATCHES", "OPEN_ITEMS", "UNEXPLAINED_DIFFERENCE"])
    item = close_item(rw)
    assert (item["state"], item["evidence"]["months"][0]["state"], item["evidence"]["months"][0]["unexplained"]) == \
        ("UNSATISFIED", "INCOMPLETE", "-100.00")
    # BNK-014: the corrected ledger export (the deposit at 1,040.00): the report is STALE until the rerun
    bk.snapshot(ledger_rows([r if r[2] != "Receipt INV-4100" else ("2026-03-05", "1040.00", r[2]) for r in LEDGER]))
    stale = report(rw)
    assert (stale["state"], stale["exportable_as_final"], stale["run_id"]) == ("STALE", False, run["run_id"])
    assert close_item(rw)["evidence"]["months"][0]["state"] == "STALE"
    run2 = i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=bk.acct, month="2026-03")
    assert run2["run_no"] == 2
    rep = report(rw)
    # R1B-REV-001: no unexplained difference, but the proposed matches and the open bank fee still gate finality
    assert (rep["run_no"], rep["state"], rep["unexplained"], rep["reasons"]) == \
        (2, "INCOMPLETE", "0.00", ["UNCONFIRMED_MATCHES", "OPEN_ITEMS"])
    assert close_item(rw)["evidence"]["months"][0]["state"] == "INCOMPLETE"
    confirm_all(bk, run2)
    fee = next(x for x in run2["items"] if x["class"] == "BANK_ONLY")
    i.dok(bk.owner, "match_resolve", company_id=bk.cid, item_id=fee["item_id"], decision="DISPOSITION",
          reason="Bank service charge, booked by the operator next month", evidence="Synthetic statement fee line")
    rep = report(rw)
    assert (rep["run_no"], rep["state"], rep["exportable_as_final"], rep["reasons"]) == (2, "COMPLETE", True, [])
    assert (rep["ledger"]["balance"], rep["explained"], rep["unexplained"]) == ("4920.00", "80.00", "0.00")
    assert {c["class"] for c in rep["classes"]} == {"MATCHED_REFERENCE", "MATCHED_EXACT", "BANK_ONLY",
                                                    "TIMING_DIFFERENCE"} or \
        {c["class"] for c in rep["classes"]} == {"MATCHED_EXACT", "BANK_ONLY", "TIMING_DIFFERENCE"}
    assert [x["ledger"] for x in rep["timing_differences"]] == ["-100.00"]
    item = close_item(rw)
    assert (item["state"], item["detail"], item["evidence"]["months"][0]["state"]) == ("SATISFIED", None, "COMPLETE")
    # a month without a run keeps the item unsatisfied
    two = close_item(rw, end="2026-04-30")
    assert (two["state"], [m["state"] for m in two["evidence"]["months"]]) == ("UNSATISFIED", ["COMPLETE", "NO_RUN"])
    # a rejected match makes the run out of date: STALE until the rerun
    rent = next(x for x in report(rw)["items"] if x["class"] == "MATCHED_EXACT" and x["bank"] == "-500.00")
    i.dok(bk.usr, "match_resolve", company_id=bk.cid, item_id=rent["item_id"], decision="REJECT",
         reason="Not the March rent payment")
    assert report(rw)["state"] == "STALE"


@pytest.mark.req("OPS-015")
def test_the_report_migration_is_reversible(tmp_path_factory, bootstrapped):
    t = Inst("wp05er", tmp_path_factory.mktemp("wp05-report-rev")).install()

    def state():
        return t.sql("SELECT (SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                     "AND column_name = 'schema_head'), to_regprocedure('public.tfai_close_checklist_wp04(uuid, "
                     "tfai_fiscal_period, date, date)') IS NOT NULL, to_regprocedure('public.tfai_close_checklist("
                     "uuid, tfai_fiscal_period, date, date)') IS NOT NULL, "
                     "(SELECT count(*) FROM tfai_tool WHERE name = 'reconciliation_report')")[0]

    head = state()
    assert head == ("60", True, True, 1)
    res = t.manage("migrate", "--database", "operator", "banking", "0011_wp05_match", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("25", False, True, 0)
    assert "RECONCILIATION_NOT_DELIVERED" in t.sql(
        "SELECT pg_get_functiondef('public.tfai_close_checklist(uuid, tfai_fiscal_period, date, date)'::regprocedure)")[0][0]
    res = t.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == head
