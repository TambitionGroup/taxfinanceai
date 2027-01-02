"""TFAI-DEC-NEXT-003, step 4 of the next version, K3: the statements as a batch with one confirmation (banking 0056; TFAI-NVR-002 OD-161, R-195 to R-197;
criteria 11.14 to 11.23, 15.2 and the known limit 1 of step 3). A line of the bank counts nowhere before a person confirmed it: not in the reconciliation,
the comparison of the invoices, a report or the balance of an account; one press confirms exactly the lines shown; a person says what one or many lines are
for, a client too, and only the CPA or the owner confirms. Isolated synthetic instances in which no line is confirmed beforehand; every expected amount is
worked out here by hand. Synthetic data only. The page has its own tests in worker/test/bookkeeping.test.mjs; what one press and one correction do in
detail is in tests/test_ledger_book.py (section 2)."""
import json
import time
import uuid
from datetime import datetime, timezone
from decimal import Decimal as D
from types import SimpleNamespace

import pytest

from .b19_world import BANK_MAP, Books
from .test_ledger_book import bank, counted, m, shown, year_id
from .test_r1c_clients import client, cpa, cw, use  # noqa: F401
from .test_statement_accept import read, verify
from .test_wp02_intake import at
from .test_wp05_chain import csv_import, new_account
from .test_wp05_match import CHQ, ledger_rows, world
from .test_wp13_invoices import buy, refused, web
from .test_wui_folders import _functions, _head

NOW = datetime(2027, 1, 20, 15, tzinfo=timezone.utc)
MONTHS = [(f"2026-{n:02d}-01", f"2026-{n:02d}-{d}") for n, d in enumerate((31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31), 1)]


def out_of(w, side="EXPENSE"):
    """The lines the comparison of the invoices sees: (day, amount)."""
    return sorted((x[0]["date"], x[0]["amt"]) for x in w["inst"].sql("SELECT tfai_invoice_lines(%s, %s, '2026-01-01', '2026-12-31')", [w["bk"].cid, side]))


def report(w):
    """The report of the bank and the cards: the closing balance and the state of each month of an account."""
    spec = w["inst"].sql("SELECT tfai_report_bank_summary(%s, 2026, f) FROM tfai_fiscal_period f WHERE f.company_id = %s AND f.id = %s", [w["bk"].cid, w["bk"].cid, w["year"]])[0][0]
    rows = next(s for s in spec["sheets"] if s["name"] == "By month")["rows"]
    return {(r[0], r[3]): (r[5], r[8]) for r in rows}


@pytest.fixture(scope="module")
def batch(tmp_path_factory, bootstrapped):
    """23 statements of two accounts for the year 2026: twelve of the chequing account with two payments a month, eleven of the savings account with one deposit; one file came twice."""
    inst = world(tmp_path_factory, "batch", lines=False)
    bk = Books(inst, "BAT")
    w = {"inst": inst, "bk": bk, "year": year_id({"inst": inst, "bk": bk})}
    at(inst, NOW)
    w["save"] = new_account(bk, "7788", name="Savings")
    inst.dok(bk.owner, "classification_rule_set", company_id=bk.cid, reason="Synthetic rules", rules=[{"contains": "OFFICE DEPOT", "direction": "OUT", "class": "OPERATING_EXPENSE"}])
    w["chq"], w["sav"], open_, held = [], [], D("5000.00"), D("0.00")
    for n, (a, b) in enumerate(MONTHS):
        text = "OFFICE DEPOT " + "LONG TEXT OF THE BANK " * 5  # more than 120 characters
        st = bank(w, a, b, [(a[:8] + "05", text, "-20.00"), (a[:8] + "20", f"SYNTHETIC SHOP {n}", "-10.00")], f"{open_:.2f}")
        open_ -= 30
        w["chq"].append(st["statement_id"])
        if n < 11:
            _, st = csv_import(bk, w["save"], a, b, [(a[:8] + "10", "SYNTHETIC DEPOSIT", "100.00")], f"{held:.2f}", f"{held + 100:.2f}")
            assert st["ok"], st
            held += 100
            w["sav"].append(st["statement_id"])
        inst.ok(bk.usr, "line_classify", company_id=bk.cid, statement_id=w["chq"][-1])
    # the same file a second time: the intake names it and makes no source of it (tests/test_wp02_intake.py); here is its receipt
    w["first"] = str(inst.sql("SELECT source_id FROM tfai_statement WHERE id = %s", [w["chq"][0]])[0][0])
    inst.sql("INSERT INTO tfai_inbox_file (company_id, file_id, revision, name, folder, state, first_seen, last_seen) VALUES (%s, 'SyntheticFile2', 'r1', 'january (1).csv', '20-Bank-Statement', 'ACCEPTED', now(), now())", [bk.cid])
    inst.sql("INSERT INTO tfai_intake_receipt (id, company_id, inbox_file_id, inbox_revision, kind, outcome, related_source_id, sha256, verifier_kind, verifier_version, agent_id, recorded_at) "
             "SELECT %s, %s, 'SyntheticFile2', 'r1', 'FILE', 'DUPLICATE', s.id, s.blob_sha256, 'APPS_SCRIPT', 'synthetic', %s, now() FROM tfai_source_record s WHERE s.id = %s", [str(uuid.uuid4()), bk.cid, str(uuid.uuid4()), w["first"]])
    # the ledger has the first two payments; an invoice of 10.00 is there for the second one
    w["snap"] = bk.snapshot(ledger_rows([("2026-01-05", "-20.00", "Paper"), ("2026-01-20", "-10.00", "Shop")]))
    inst.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, reason="Synthetic rules", rules={"tolerances": {}, "ledger_accounts": {bk.acct: CHQ}, "fx_rates": []})
    w["bill"] = buy(w, "SYNTHETIC SHOP 0", "10.00", "2026-01-19", gst=None, buyer=None)[0]
    return w


# R-195, R-196 (11.14, 11.17; known limit 1 of step 3)
def test_a_year_of_statements_stands_in_one_list_and_counts_nowhere_before_the_one_press(batch):
    w, inst, bk = batch, batch["inst"], batch["bk"]
    r = web(w, "line_confirm_list", fiscal_year=2026, period_end="2026-12-31")
    assert (len(r["statements"]), len(r["lines"]), r["more"]) == (23, 35, False)
    assert {(x["account"], x["statements"], x["lines"], x["in_minor"], x["out_minor"], x["to_clarify"]) for x in r["waiting"]} == {("Chequing", 12, 24, 0, m("360.00"), 12), ("Savings", 11, 11, m("1100.00"), 0, 11)}
    assert [(x["account"], x["kind"], x["currency"]) for x in r["accounts"]] == [("Chequing", "BANK", "CAD"), ("Savings", "BANK", "CAD")]
    assert [(x["name"], x["source_id"]) for x in r["repeated"]] == [("january (1).csv", w["first"])], "the file that came twice is named and counts once"
    assert [(x["account_id"], x["from"], x["to"]) for x in r["missing"]] == [(w["save"], "2026-12-01", "2026-12-31")]
    assert web(w, "todo_list")["lines"] == 35
    # nothing of it counts yet
    assert out_of(w) == [] and out_of(w, "INCOME") == []
    assert {v for v in report(w).values()} <= {(None, "Statement not confirmed"), (None, "No statement")} and report(w)[("Chequing", "2026-03")] == (None, "Statement not confirmed")
    run = inst.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=bk.acct, month="2026-01")
    assert [x for x in run["items"] if x["lines"]] == [] and inst.sql("SELECT statement_closing_minor FROM tfai_recon_run WHERE id = %s", [run["run_id"]]) == [(None,)]
    web(w, "invoice_reconcile", fiscal_year=2026, side="EXPENSE")
    doc = next(d for d in web(w, "invoice_list", fiscal_year=2026, side="EXPENSE", details=True)["sides"][0]["documents"] if d["source_id"] == w["bill"])
    assert not doc.get("paid"), "a payment that nobody confirmed settles no invoice"
    assert "LINES_UNCONFIRMED" in json.dumps(web(w, "year_review", fiscal_year=2026, period_end="2026-12-31")), "the year cannot be reviewed yet (13.10)"
    # one press for the whole list, twice quickly
    marks = {}
    for x in r["lines"]:
        marks.setdefault(x["statement_id"], []).append(x["mark"])
    marks = [{"statement_id": s, "lines": " ".join(v)} for s, v in marks.items()]
    done = web(w, "line_confirm", statements=marks)
    assert (done["outcome"], done["lines"], done["statements"], done["to_clarify"]) == ("RECORDED", 35, 23, 23)
    assert web(w, "line_confirm", statements=marks)["outcome"] == "UNCHANGED"
    assert inst.sql("SELECT count(*), count(DISTINCT line_id) FROM tfai_line_confirmation_item WHERE company_id = %s", [bk.cid]) == [(35, 35)]
    # and now it counts: every line once
    assert out_of(w) == sorted([(a[:8] + "05", m("20.00")) for a, _ in MONTHS] + [(a[:8] + "20", m("10.00")) for a, _ in MONTHS]) and len(out_of(w, "INCOME")) == 11
    got = report(w)
    assert D(str(got[("Chequing", "2026-01")][0])) == D("4970.00") and D(str(got[("Chequing", "2026-12")][0])) == D("4640.00") and D(str(got[("Savings", "2026-11")][0])) == D("1100.00")
    assert got[("Savings", "2026-12")] == (None, "No statement")
    run = inst.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=bk.acct, month="2026-01")
    assert run["unchanged"] is False and len([x for x in run["items"] if x["lines"]]) == 2, "what was confirmed makes the reconciliation again"
    assert inst.sql("SELECT statement_closing_minor FROM tfai_recon_run WHERE id = %s", [run["run_id"]]) == [(m("4970.00"),)]
    doc = next(d for d in web(w, "invoice_list", fiscal_year=2026, side="EXPENSE", details=True)["sides"][0]["documents"] if d["source_id"] == w["bill"])
    assert len(doc["paid"]) == 1, "the comparison of the invoices was made again with the press"
    r = web(w, "line_confirm_list", fiscal_year=2026, period_end="2026-12-31", state="ALL")
    assert not r["waiting"] and {x["party"] for x in r["papers"]} == {"SYNTHETIC SHOP 0"}, "the paper stands beside the line it was paid with"
    assert web(w, "todo_list")["lines"] == 0


# R-197 (11.21, 11.23)
def test_a_correction_takes_only_its_line_out_of_every_result_until_it_is_confirmed_again(batch):
    w, inst = batch, batch["inst"]
    st = w["chq"][11]
    x = [y for y in web(w, "line_confirm_list", statement_id=st, state="ALL")["lines"]]
    assert counted(w, st) == (2, 2)
    web(w, "line_correct", statement_id=st, reason_code="WRONG_AMOUNT", lines=[{"line_no": 1, "version_no": 1, "amount": "10.00"}, {"line_no": 2, "version_no": 1, "amount": "20.00"}])
    assert counted(w, st) == (0, 2) and ("2026-12-05", m("20.00")) not in out_of(w) and report(w)[("Chequing", "2026-12")] == (None, "Statement not confirmed")
    r, marks = shown(w)
    assert [(y["line_id"], y["corrected"]) for y in r["lines"]] == [(y["line_id"], True) for y in x]
    web(w, "line_confirm", statements=marks)
    assert ("2026-12-05", m("10.00")) in out_of(w) and ("2026-12-20", m("20.00")) in out_of(w)
    h = web(w, "line_confirm_list", line_id=x[0]["line_id"])
    assert [(v["version_no"], v["amount_minor"]) for v in h["versions"]] == [(2, m("10.00")), (1, m("20.00"))] and h["classes"][-1]["class"] == "OPERATING_EXPENSE"
    assert inst.sql("SELECT count(*) FROM tfai_txn_line t WHERE t.company_id = %s AND NOT tfai_line_counts(t.company_id, t.id)", [w["bk"].cid]) == [(0,)], "the lines of the other months stayed confirmed"


# R-197, R-195 (11.20, 15.2)
def test_a_statement_that_does_not_add_up_is_named_with_its_difference_and_the_others_go_on(batch):
    w, bk = batch, batch["bk"]
    card = new_account(bk, "5511", kind="CARD", name="Card")
    _, good = csv_import(bk, card, "2026-01-01", "2026-01-31", [("2026-01-09", "SYNTHETIC FUEL", "-30.00")], "0.00", "30.00")
    _, bad = csv_import(bk, card, "2026-02-01", "2026-02-28", [("2026-02-09", "SYNTHETIC FUEL", "-40.00")], "30.00", "80.00")
    assert good["ok"] and bad["ok"], (good, bad)
    r, marks = shown(w)
    assert [(x["statement_id"], x["reason"], x["difference_minor"], x["currency"]) for x in r["failed"]] == [(bad["statement_id"], "BALANCE_MISMATCH", m("10.00"), "CAD")]
    assert {x["statement_id"] for x in marks} == {good["statement_id"]}
    assert [(x["opening_minor"], x["closing_minor"]) for x in r["failed"]] == [(m("30.00"), m("80.00"))], "the page names the balances that do not agree"
    # a wrong amount is refused with its line and its field
    for field, value in (("amount", "1.234"), ("amount", "99999999999999.00"), ("description", " ")):
        no = w["inst"].web_call(bk.owner, "line_correct", company_id=bk.cid, statement_id=bad["statement_id"], reason_code="WRONG_AMOUNT", lines=[{"line_no": 1, "version_no": 1, field: value}])
        assert (no["ok"], no.get("row"), no.get("field")) == (False, 1, field), (field, value, no)
    assert web(w, "line_confirm", statements=marks)["lines"] == 1 and counted(w, bad["statement_id"]) == (0, 1)
    one = web(w, "line_confirm_list", statement_id=bad["statement_id"], state="ALL")
    assert [(x["line_no"], x["out_minor"]) for x in one["lines"]] == [(1, m("40.00"))], "its lines are there for the correction beside the original"
    assert refused(w, "line_confirm", statements=[{"statement_id": bad["statement_id"], "lines": one["lines"][0]["mark"]}])[0] == "E-STATEMENT-CHECK"
    web(w, "line_correct", statement_id=bad["statement_id"], reason_code="WRONG_AMOUNT", lines=[{"line_no": 1, "version_no": 1, "amount": "50.00"}])
    r, marks = shown(w)
    assert not r["failed"] and [x["statement_id"] for x in marks] == [bad["statement_id"]]


# finding 5 of the review of block 2 (the full pass)
def test_the_sums_of_a_statement_over_two_years_cover_all_its_lines(batch):
    w, bk = batch, batch["bk"]
    acct = new_account(bk, "6622", name="Over two years")
    _, st = csv_import(bk, acct, "2025-12-15", "2026-01-14", [("2025-12-20", "SYNTHETIC BEFORE", "100.00"), ("2026-01-05", "SYNTHETIC AFTER", "-30.00")], "0.00", "70.00")
    r = web(w, "line_confirm_list", account_id=acct, fiscal_year=2026, period_end="2026-12-31", state="ALL")
    x = next(s for s in r["statements"] if s["statement_id"] == st["statement_id"])
    assert (x["opening_minor"], x["in_minor"], x["out_minor"], x["closing_minor"]) == (0, m("100.00"), m("30.00"), m("70.00"))
    assert (x["lines"], x["waiting"], x["others"], x["others_waiting"]) == (1, 1, 1, 1) and [y["description"] for y in r["lines"]] == ["SYNTHETIC AFTER"]
    area = next(s for s in web(w, "area_banking", fiscal_year=2026)["statements"] if s["id"] == st["statement_id"])
    assert (area["lines"], area["waiting"], area["others_waiting"]) == (1, 1, 1), area
    # the whole statement in one list has no other lines
    whole = web(w, "line_confirm_list", statement_id=st["statement_id"], state="ALL")
    assert len(whole["lines"]) == 2 and "others" not in whole["statements"][0]
    web(w, "line_confirm", statements=[{"statement_id": st["statement_id"], "lines": " ".join(y["mark"] for y in whole["lines"])}])


# R-195 (11.16)
def test_a_reading_with_two_exchanged_amounts_waits_with_its_reason_and_an_equal_mistake_waits_for_the_person(batch):
    w, bk = batch, batch["bk"]
    acct = new_account(bk, "9911", name="Reserve")
    paper = [("period_start", "2026-01-01"), ("period_end", "2026-01-31"), ("opening_balance", "100.00"), ("closing_balance", "70.00"), ("line.1.date", "2026-01-04"), ("line.1.amount", "-10.00"), ("line.1.description", "Synthetic fee"),
             ("line.2.date", "2026-01-05"), ("line.2.amount", "-20.00"), ("line.2.description", "Synthetic shop")]
    wrong = [(k, {"line.1.amount": "-20.00", "line.2.amount": "-10.00"}.get(k, v)) for k, v in paper]
    x = read(bk, wrong, "9911")
    r = web(w, "line_confirm_list", account_id=acct)
    assert [(y["source_id"], y["reasons"]) for y in r["readings"]] == [(x["sid"], ["SECOND_READING"])]
    verify(bk, x, paper)
    r = web(w, "line_confirm_list", account_id=acct)
    assert len(r["readings"]) == 1 and "READINGS_DIFFER" in r["readings"][0]["reasons"] and not r["lines"], "it adds up and is not used"
    # both readings make the same mistake: the lines are there, and they wait for a person beside the original
    y = read(bk, wrong, "9911")
    verify(bk, y, wrong)
    r = web(w, "line_confirm_list", account_id=acct)
    assert all(not l.get("confirmation") for l in r["lines"]) and not w["inst"].sql("SELECT 1 FROM tfai_txn_line t WHERE t.account_id = %s AND tfai_line_counts(t.company_id, t.id)", [acct])


# R-197 (11.17, 11.19)
def test_a_person_says_what_many_lines_are_for_and_the_press_confirms_them(batch):
    w, inst, bk = batch, batch["inst"], batch["bk"]
    acct = new_account(bk, "3300", name="Second account")
    _, st = csv_import(bk, acct, "2026-01-01", "2026-01-31", [("2026-01-04", "SYNTHETIC A", "-1.00"), ("2026-01-05", "SYNTHETIC B", "-2.00"), ("2026-01-06", "SYNTHETIC C", "-3.00")], "10.00", "4.00")
    ids = [x["line_id"] for x in web(w, "line_confirm_list", statement_id=st["statement_id"])["lines"]]
    assert refused(w, "line_answer", line_ids=[], note="x")[0] == "E-INPUT" and refused(w, "line_answer", line_ids=ids)[0] == "E-INPUT-MISSING"
    assert refused(w, "line_answer", line_ids=[ids[0], bk.cid], note="Chairs")[0] == "E-NOT-FOUND"
    r = web(w, "line_answer", line_ids=ids[:2], note="Chairs", source_id=w["bill"])
    assert (r["outcome"], r["lines"], r["changed"], r["confirmed"]) == ("RECORDED", 2, 2, 0) and counted(w, st["statement_id"]) == (0, 3), "a note confirms nothing"
    assert web(w, "line_answer", line_ids=ids[:2], note="Chairs")["outcome"] == "UNCHANGED"
    r = web(w, "line_answer", line_ids=ids[:2], **{"class": "CAPITAL_EXPENDITURE"})
    assert (r["changed"], r["confirmed"]) == (2, 2) and counted(w, st["statement_id"]) == (2, 3)
    r = web(w, "line_confirm_list", statement_id=st["statement_id"], state="ALL")
    assert {(x["line_id"], x["note"], x["source_id"]) for x in r["notes"]} == {(i, "Chairs", w["bill"]) for i in ids[:2]} and w["bill"] in r["originals"]
    assert [bool(x.get("confirmation")) for x in r["lines"]] == [True, True, False]
    # an AI only proposes it, the class as much as the note: nothing is stored under the name of a person before that person agrees (finding B1)
    stored = lambda: inst.sql("SELECT (SELECT count(*) FROM tfai_line_class WHERE company_id = %s), (SELECT count(*) FROM tfai_line_note WHERE company_id = %s)", [bk.cid, bk.cid])[0]  # noqa: E731
    was = stored()
    said = {"line_ids": [ids[2]], "note": "A client paid", "class": "REVENUE_RECEIPT"}
    for x in ({k: v for k, v in said.items() if k != "note"}, {k: v for k, v in said.items() if k != "class"}, said):
        p = inst.call(bk.owner, "line_answer", company_id=bk.cid, **x)
        assert (p["ok"], p["outcome"]) == (True, "AWAITING_USER_CONFIRMATION"), p
    assert stored() == was and counted(w, st["statement_id"]) == (2, 3)
    d = next(x for x in web(w, "decision_list", state="PENDING")["decisions"] if x["tool"] == "line_answer" and x["input"].get("note") and x["input"].get("class"))
    assert d["subject_current"] == "UNCHANGED" and [(x["date"], x["description"], x["amount_minor"]) for x in d["about"]] == [("2026-01-06", "SYNTHETIC C", -300)], d
    # the person agrees: now it stands, and the line is confirmed by that person; a proposal made for the line as it was is out of date
    assert web(w, "decision_confirm", decision_id=d["decision_id"], decision_sha256=d["decision_sha256"])["ok"] and counted(w, st["statement_id"]) == (3, 3)
    assert inst.sql("SELECT note FROM tfai_line_note WHERE line_id = %s", [ids[2]]) == [("A client paid",)]
    late = [x for x in web(w, "decision_list", state="PENDING")["decisions"] if x["tool"] == "line_answer"]
    assert len(late) == 2
    assert {refused(w, "decision_confirm", decision_id=x["decision_id"], decision_sha256=x["decision_sha256"])[0] for x in late} == {"E-DECISION-STALE"}
    h = web(w, "line_confirm_list", line_id=ids[0])
    assert h["notes"][0]["note"] == "Chairs" and h["classes"][0]["class"] == "CAPITAL_EXPENDITURE"


# R-197 (11.19)
def test_a_client_says_what_a_line_is_for_and_confirms_nothing(cw, client):  # noqa: F811
    a, inst = cw["cos"]["A"], cw["inst"]
    inst.settle(a["owner"], "profile_set", company_id=a["cid"], fiscal_year_end="05-31", fiscal_period_start="2026-06-01", functional_currency="CAD")
    bk = SimpleNamespace(i=inst, cid=a["cid"], owner=a["owner"], usr=a["owner"], smap=inst.ok(a["owner"], "mapping_create", company_id=a["cid"], kind="STATEMENT", spec=BANK_MAP)["mapping_id"])
    acct = new_account(bk, "6677", name="Client account")
    _, st = csv_import(bk, acct, "2026-08-01", "2026-08-31", [("2026-08-04", "SYNTHETIC A", "-1.00"), ("2026-08-05", "SYNTHETIC B", "-2.00")], "10.00", "7.00")
    assert st["ok"], st
    r = use(cw, client, "line_confirm_list", a, statement_id=st["statement_id"])
    assert r["ok"] and len(r["lines"]) == 2, r
    ids = [x["line_id"] for x in r["lines"]]
    marks = [{"statement_id": st["statement_id"], "lines": " ".join(x["mark"] for x in r["lines"])}]
    denied = lambda: inst.sql("SELECT count(*) FROM tfai_audit_event WHERE action LIKE 'DENY%%' AND (company_id = %s OR company_id IS NULL)", [a["cid"]])[0][0]  # noqa: E731
    before = denied()
    assert use(cw, client, "line_confirm", a, statements=marks)["code"] == "E-AUTH-ROLE" and denied() > before, "refused and on record"
    said = use(cw, client, "line_answer", a, line_ids=[ids[0]], note="The new desk", **{"class": "CAPITAL_EXPENDITURE"})
    assert (said["ok"], said["changed"], said["confirmed"]) == (True, 1, 0), said
    w = {"inst": inst}
    assert counted(w, st["statement_id"]) == (0, 2)
    got = cpa(cw, a, "line_confirm_list", statement_id=st["statement_id"])
    assert next(x["class"] for x in got["lines"] if x["line_id"] == ids[0]) == "CAPITAL_EXPENDITURE" and got["notes"][0]["note"] == "The new desk"
    # what the CPA confirmed is not changed by the client any more
    cpa(cw, a, "line_confirm", statements=[{"statement_id": st["statement_id"], "lines": " ".join(x["mark"] for x in got["lines"])}])
    assert counted(w, st["statement_id"]) == (2, 2)
    assert use(cw, client, "line_answer", a, line_ids=[ids[0]], **{"class": "OPERATING_EXPENSE"})["code"] == "E-CONFIRM-PERSON"
    assert use(cw, client, "todo_list", a)["lines"] == 0


def test_a_year_with_many_lines_is_shown_and_confirmed_quickly(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "bsize", lines=False)
    bk = Books(inst, "BSZ")
    w = {"inst": inst, "bk": bk, "year": year_id({"inst": inst, "bk": bk})}
    st = bank(w, "2026-01-01", "2026-01-31", [(f"2026-01-{1 + n % 31:02d}", f"SYNTHETIC {n}", "-1.00") for n in sorted(range(1200), key=lambda n: n % 31)], "5000.00")
    t = time.monotonic()
    r = web(w, "line_confirm_list", fiscal_year=2026, period_end="2026-12-31")
    read_ = time.monotonic() - t
    marks = [{"statement_id": st["statement_id"], "lines": " ".join(x["mark"] for x in r["lines"])}]
    t = time.monotonic()
    assert web(w, "line_confirm", statements=marks)["lines"] == 1200
    assert read_ < 5 and time.monotonic() - t < 15, (read_, time.monotonic() - t)


def test_the_batch_goes_back_and_forward_and_stays_once_a_person_has_written_a_note(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "bback", lines=False)
    bk = Books(inst, "BBK")
    w = {"inst": inst, "bk": bk, "year": year_id({"inst": inst, "bk": bk})}
    st = bank(w, "2026-01-01", "2026-01-31", [("2026-01-05", "SYNTHETIC SHOP", "-30.00")], "500.00")["statement_id"]
    head, tools = _head(inst), "SELECT name, params, types, client_use, description FROM tfai_tool ORDER BY name"
    was = _functions(inst), inst.sql(tools)
    inst.manage("migrate", "--database", "operator", "banking", "0055_year_import")
    assert _head(inst) == 69 and inst.sql("SELECT to_regclass('public.tfai_line_note') IS NULL AND to_regprocedure('public.tfai_line_answer_do(uuid,bigint,jsonb)') IS NULL") == [(True,)]
    inst.manage("migrate", "--database", "operator", "--noinput")
    assert _head(inst) == head and (_functions(inst), inst.sql(tools)) == was
    line = web(w, "line_confirm_list", statement_id=st)["lines"][0]["line_id"]
    web(w, "line_answer", line_ids=[line], note="Chairs")
    r = inst.manage("migrate", "--database", "operator", "banking", "0055_year_import", check=False)
    assert r.returncode != 0 and "-HISTORY" in r.stdout + r.stderr and _head(inst) == 70
