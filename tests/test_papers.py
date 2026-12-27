# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 5 (TFAI-DEC-NEXT-004; TFAI-NVR-002 R-093 to R-097, R-138, R-175 to R-179; schema head 78): the papers of the CPA for a fiscal year.
Which papers a company gets, by the rule, by the AI and by a person; the papers and letters themselves with every figure worked out here by hand;
what holds a paper back; versions; the firm and the texts of the letters. Three invented companies: one that consults and owes HST, one shop with
stock and people on the payroll, one that consults without HST. Synthetic data only."""
import json
import os
import re
from pathlib import Path
from xml.etree import ElementTree

import pytest

from .step5_world import Y, chart, company, later, trial_balance
from .test_wp01_settings import TAX, TAX_NONE
from .test_wp06_cpa import pdf_reading, record
from .test_wp09a_backup import binding_of
from .test_wp12_desk import _functions, _head
from .test_wp13_invoices import buy, refused, run, sell, web
from .test_wp15_registers import put
from .test_wp16_cpa import period
from .test_wp18_gst import newest
from .test_worker import run_node

CODES = {"1010": "1001", "2100": "2707", "1200": "1060", "2000": "2620", "2400": "2780", "2210": "2680", "2300": "2627", "2310": "2680", "5000": "9060", "5010": "8622", "5200": "8810", "5300": "8810",
         "5400": "8523", "5900": "8715", "1500": "1774", "3500": "3500", "4000": "8000"}
EASY = {"year_end": "2026-12-31", "ccpc": "YES", "associated": "NO", "psb": "NO", "establishments": "ONTARIO", "aaii": "0.00", "compliance": "YES"}
GATED = ["FINANCIAL_STATEMENTS", "ADJUSTED_TRIAL_BALANCE", "SHAREHOLDER_ADVANCES", "T2_RETURN", "LETTER_T2", "LETTER_TAX_INSTALMENTS", "HST_INSTALMENT_INSTRUCTIONS", "LETTER_HST_INSTALMENTS", "LETTER_HST_PAYMENT", "GST_WORKING_COPY"]
FREE_OF_THE_BOOKS = ["ENGAGEMENT_LETTERS", "COURTESY_LETTER"]
TWELVE = GATED + FREE_OF_THE_BOOKS


def c(v):
    return round(float(v) * 100)


def ai(w, tool, **p):
    """The AI of the owner calls: a tool that only a person may use refuses it."""
    return w["inst"].call(w["bk"].owner, tool, company_id=w["bk"].cid, **{"fiscal_year": Y, **p})


def press(w, tool, **p):
    """A person in the web app; the answer, also a refusal, whole."""
    return w["inst"].web_call(w["bk"].owner, tool, company_id=w["bk"].cid, **{"fiscal_year": Y, **p})


def no(r):
    assert r.get("ok") is False, r
    return r["code"], r.get("field"), r.get("row")


def listed(w):
    r = web(w, "paper_list", fiscal_year=Y)
    r["by"] = {x["code"]: x for x in r["papers"]}
    r["s"] = {x["code"]: x for x in r["schedules"]}
    return r


def needed(r):
    return [x["code"] for x in r["papers"] if x["state"] != "NOT_NEEDED"]


def made(w, *codes):
    """Orders the papers, and the script writes them into the Drive. An order it has not taken yet would only be replaced, without a new version."""
    r = web(w, "paper_make", fiscal_year=Y, **({"codes": list(codes)} if codes else {}))
    w["inst"].sql("UPDATE tfai_output SET state = 'WRITTEN', closed_at = requested_at WHERE company_id = %s AND state = 'REQUESTED'", [w["bk"].cid])
    return {x["code"]: x["state"] for x in r["papers"]}


def reconcile(w):
    return web(w, "reconcile_year", fiscal_year=Y)


def sheet(w, report, name, variant=""):
    return newest(w, report, variant)[3][name]


def marked(w, report, name):
    """The rows of a sheet with the mark of each (H heading, S sum, T total)."""
    s = next(x for x in newest(w, report)[2]["sheets"] if x["name"] == name)
    return list(zip(s["marks"], s["rows"], strict=True))


def words(w, report, name="Letter"):
    """The text of a sheet; of a letter also what stands below its table."""
    return "\n".join(str(x[0] or "") for k, rows in newest(w, report)[3].items() if k == name or (name == "Letter" and k.startswith("Letter ")) for x in rows)


def form(w, name, report="T2_RETURN"):
    """The lines of a form by their number; a line stands at more than one place only with one figure."""
    out = {}
    for line, _, entry, amount, _ in sheet(w, report, name):
        if line:
            v = amount if amount is not None else entry or None  # nothing is there: neither an amount nor a word
            assert out.setdefault(line, v) == v, (name, line)
    return out


def owed(w):
    return next(x[3] for x in sheet(w, "T2_RETURN", "Return pages 4 to 9") if x[1] == "Balance: owed, or refund with a minus sign")


# ---------------------------------------------------------------- the company that consults
# (day, text, {account: amount, debit positive}); 10,000.00 stood in the bank at the start of the year, paid in for the shares
ROWS = [("2026-01-14", "Northwind Software N-1", {"5300": "1000.00", "2210": "130.00", "1010": "-1130.00"}), ("2026-02-10", "Maple Client S-1", {"1200": "45200.00", "4000": "-40000.00", "2210": "-5200.00"}),
        ("2026-03-05", "Payment of Maple Client S-1", {"1010": "45200.00", "1200": "-45200.00"}), ("2026-06-10", "Cedar Client S-2", {"1200": "22600.00", "4000": "-20000.00", "2210": "-2600.00"}),
        ("2026-07-06", "Payment of Cedar Client S-2", {"1010": "22600.00", "1200": "-22600.00"}), ("2026-08-03", "Pat pays in", {"1010": "500.00", "2400": "-500.00"}), ("2026-09-01", "Advance to Pat", {"2400": "3000.00", "1010": "-3000.00"}),
        ("2026-09-30", "Bank fee", {"5900": "10.00", "1010": "-10.00"})]
BANK = [("2026-01-14", "NORTHWIND SOFTWARE", "-1130.00"), ("2026-03-05", "MAPLE CLIENT S-1", "45200.00"), ("2026-07-06", "CEDAR CLIENT S-2", "22600.00"), ("2026-08-03", "PAT EXAMPLE", "500.00"), ("2026-09-01", "PAT EXAMPLE", "-3000.00"), ("2026-09-30", "MONTHLY FEE", "-10.00")]
# the CPA adds the accounting fee of the year, which the ledger does not hold: 58,990.00 of net income become 58,740.00
FEE = [("aje_1.date", "2026-12-31"), ("aje_1.description", "Accounting fee of the year"), ("aje_1.line.1.account_code", "5900"), ("aje_1.line.1.debit", "250.00"), ("aje_1.line.2.account_code", "2000"), ("aje_1.line.2.credit", "250.00")]


@pytest.fixture(scope="module")
def cw(tmp_path_factory, bootstrapped):
    w = company(tmp_path_factory, "papers", ROWS, BANK, None, codes=CODES, tax={"F-039": "ANNUAL", "F-040": False}, balance=True)
    buy(w, "Northwind Software", "1130.00", "2026-01-12", number="N-1", subtotal="1000.00", tax="130.00", terms="Net 30", lines=[("Licence of the year", "1000.00")])
    sell(w, "Maple Client", "45200.00", "2026-02-10", "S-1", tax="5200.00", subtotal="40000.00")
    sell(w, "Cedar Client", "22600.00", "2026-06-10", "S-2", tax="2600.00", subtotal="20000.00")
    run(w, "EXPENSE")
    run(w, "INCOME")
    return w


# R-176 (12.16), R-093 (12.1): without the AI the starting set applies, each paper with its reason
def test_the_list_of_the_year_by_the_rule(cw):
    r = listed(cw)
    assert (r["fiscal_year"], r["period_end"], r["stage"], "ai" in r, r["uncovered"], r["answered"]) == (Y, "2026-12-31", "OPEN", False, [], [])
    assert [x["number"] for x in r["papers"]] == [f"P{n:02d}" for n in (*range(1, 13), *range(21, 34))] and needed(r) == TWELVE
    assert {k: (x["reason_code"], x.get("count"), x.get("fixed", False)) for k, x in r["by"].items() if k in TWELVE} == {
        "FINANCIAL_STATEMENTS": ("FIXED", None, True), "ADJUSTED_TRIAL_BALANCE": ("FIXED", None, True), "SHAREHOLDER_ADVANCES": ("ACCOUNTS", 1, False), "T2_RETURN": ("FIXED", None, True), "LETTER_T2": ("START", None, False),
        "LETTER_TAX_INSTALMENTS": ("START", None, False), "HST_INSTALMENT_INSTRUCTIONS": ("INSTALMENTS", None, False), "LETTER_HST_INSTALMENTS": ("INSTALMENTS", None, False), "LETTER_HST_PAYMENT": ("START", None, False),
        "GST_WORKING_COPY": ("REGISTERED", None, True), "ENGAGEMENT_LETTERS": ("START", None, False), "COURTESY_LETTER": ("START", None, False)}
    # what else fits the accounts is proposed, not added
    assert {k for k, x in r["by"].items() if x.get("suggested")} == {"PAPER_GST", "PAPER_RELATED_PARTIES"} and r["by"]["PAPER_INVENTORY"]["reason_code"] == "NO_ACCOUNT"
    assert all(x["source"] == "RULE" for x in r["papers"] + r["schedules"])
    assert {k: x["state"] for k, x in r["s"].items() if x.get("fixed")} == {"1": "NEEDED", "100": "NEEDED", "125": "NEEDED", "141": "NEEDED"}
    assert (r["s"]["24"]["state"], r["s"]["101"]["state"], r["s"]["8"]["state"], r["s"]["50"]["state"], r["s"]["9"]["state"]) == ("NOT_NEEDED", "NOT_NEEDED", "NOT_NEEDED", "UNCLEAR", "UNCLEAR")
    # each account with a balance is a fact that leads to its papers
    facts = {f["key"]: f for f in r["facts"]}
    assert facts["ACCOUNT:2400"]["papers"] == ["SHAREHOLDER_ADVANCES", "PAPER_RELATED_PARTIES"] and facts["ACCOUNT:1010"]["papers"] == ["RECONCILIATION"] and "ACCOUNT:1200" not in facts
    assert (facts["SETTING:GST"]["value"], facts["INSTALMENTS:HST"]["value"], facts["ANSWER:CCPC"]["value"], facts["REGISTER:SHAREHOLDER"]["count"]) == ("YES", "REQUIRED", "UNKNOWN", 0)


# R-175 (11.12), R-138 (19.6)
def test_the_papers_wait_until_the_year_is_reconciled(cw):
    w = cw
    r = listed(w)
    assert r["gate"] == [{"code": "NOT_RECONCILED", "reason": "NO_RUN", "count": 1}]
    assert {k: [x["code"] for x in r["by"][k]["waits"]] for k in TWELVE} == {**dict.fromkeys(GATED, ["NOT_RECONCILED"]), **dict.fromkeys(FREE_OF_THE_BOOKS, [])}
    x = press(w, "paper_make", codes=["FINANCIAL_STATEMENTS", "T2_RETURN"])
    assert (no(x), x["items"]) == (("E-PAPER-WAITS", "codes", None), [{"code": "NOT_RECONCILED", "count": 1}])
    assert no(press(w, "paper_make", codes=["FINANCIAL_STATEMENTS", "PAPER_INVENTORY"])) == ("E-PAPER-NOT-LISTED", "codes", 2)
    # the work of the AI: the list can be made, the papers follow the reconciliation
    steps = {s["code"]: s for s in ai(w, "ai_steps")["steps"]}
    assert [x["what"] for x in steps["DIFFERENCES"]["items"] if x["what"] != "EXPLAIN"] == ["RECONCILE"] and [x["what"] for x in steps["PAPER_LIST"]["items"]] == ["PAPER_LIST"]
    assert (steps["PAPER_LIST"]["state"], steps["PAPER_MAKE"]["state"], steps["PAPER_MAKE"]["waits_for"]) == ("OPEN", "WAITS", [7, 8])
    assert [x["id"] for x in steps["PAPER_MAKE"]["items"]] == ["ENGAGEMENT_LETTERS", "COURTESY_LETTER"]
    # the two that need nothing of the books are made
    assert made(w, *FREE_OF_THE_BOOKS) == dict.fromkeys(FREE_OF_THE_BOOKS, "ORDERED")
    assert w["inst"].sql("SELECT report FROM tfai_output WHERE company_id = %s AND spec ->> 'layout' IN ('PAPER', 'LETTER') ORDER BY 1", [w["bk"].cid]) == [(k,) for k in sorted(FREE_OF_THE_BOOKS)]


# R-093 (12.1, 12.7), R-095 (12.10), R-176 (12.19)
def test_twelve_papers_are_made_and_a_missing_answer_leaves_its_lines_empty(cw):
    w = cw
    reconcile(w)
    r = listed(w)
    assert r["gate"] == [] and {k for k in TWELVE if r["by"][k]["waits"]} == {"LETTER_T2", "LETTER_TAX_INSTALMENTS"} and r["by"]["LETTER_T2"]["waits"][0]["code"] == "TAX_NOT_CALCULATED"
    assert (r["tax"]["state"], {q["code"] for q in r["tax"]["missing"]} >= {"NEED_CCPC", "NEED_ASSOCIATED"}) == ("CPA_CONFIRMATION_REQUIRED", True), r["tax"]
    assert made(w) == {**dict.fromkeys(GATED, "ORDERED"), "LETTER_T2": "WAITS", "LETTER_TAX_INSTALMENTS": "WAITS", **dict.fromkeys(FREE_OF_THE_BOOKS, "UNCHANGED")}
    # nothing is assumed: no small business deduction, no tax; what the ledger says is there
    p = form(w, "Return pages 4 to 9")
    assert {k: p[k] for k in ("400", "410", "430", "700", "760", "770")} == dict.fromkeys(("400", "410", "430", "700", "760", "770")) and owed(w) is None
    assert form(w, "Return pages 1 to 3")["300"] == form(w, "Schedule 1")["300"] == form(w, "Schedule 125")["9999"] == c("58990.00")
    asked = " ".join(str(v) for row in sheet(w, "T2_RETURN", "Open points") for v in row).lower()
    assert "associated" in asked and "canadian-controlled" in asked
    kept = {x[0]: x[2] for x in sheet(w, "T2_RETURN", "Schedules")}
    assert (kept["1"], kept["50"], kept["24"]) == ("Needed", "To be decided", "Not needed")
    # the answers of the year: only what they change is a new version
    put(w, "TAX_YEAR", **EASY)
    assert listed(w)["tax"]["state"] == "CALCULATED"
    assert made(w) == {**dict.fromkeys(TWELVE, "UNCHANGED"), "T2_RETURN": "ORDERED", "LETTER_T2": "ORDERED", "LETTER_TAX_INSTALMENTS": "ORDERED"}
    assert made(w) == dict.fromkeys(TWELVE, "UNCHANGED")
    r = listed(w)
    assert {k: r["by"][k]["output"]["version"] for k in TWELVE} == {**dict.fromkeys(TWELVE, 1), "T2_RETURN": 2}
    assert newest(w, "T2_RETURN")[1] == "40-CPA-Worksheets/2026" and newest(w, "FINANCIAL_STATEMENTS")[0].startswith("P01 Financial statements 2026")
    # 12.15: the notice stands in every paper, and none is signed
    for k in TWELVE:
        s = newest(w, k)[2]
        assert (s["draft"], s["layout"]) == ("Draft prepared for the CPA. Not filed.", "LETTER" if k.startswith("LETTER") or k in ("HST_INSTALMENT_INSTRUCTIONS", *FREE_OF_THE_BOOKS) else "PAPER"), k
        assert s["head"]["company"] and "Signature: ____________________________" in str(s) or s["layout"] == "PAPER", k


# R-095 (12.3, 12.5), R-178 (12.20), R-176 (12.18)
def test_an_entry_of_the_cpa_changes_the_papers_and_opens_its_account(cw):
    w = cw
    w["src"], w["rec"] = pdf_reading(w["bk"], FEE, kind="OTHER", label="cpa-fee")
    assert record(w, locator="aje_1", kind="BOOK")["ok"]
    x = press(w, "paper_make", codes=["ADJUSTED_TRIAL_BALANCE"])
    assert (no(x), x["items"], listed(w)["gate"]) == (("E-PAPER-WAITS", "codes", None), [{"code": "NOT_RECONCILED", "count": 1}], [{"code": "NOT_RECONCILED", "reason": "OUT_OF_DATE", "count": 1}])
    reconcile(w)
    r = listed(w)
    assert [(x["account"], x["name"], x["amount_minor"], x["paper"]) for x in r["uncovered"]] == [("2000", "Accounts payable", c("-250.00"), "PAPER_PAYABLES")]
    points = [x for x in web(w, "year_review", fiscal_year=Y)["missing"] if x["code"] == "ACCOUNT_WITHOUT_PAPER"]
    assert [(x["account"], x["paper"]) for x in points] == [("2000", "PAPER_PAYABLES")]
    assert made(w) == {**dict.fromkeys(TWELVE, "UNCHANGED"), **dict.fromkeys(("FINANCIAL_STATEMENTS", "ADJUSTED_TRIAL_BALANCE", "T2_RETURN", "LETTER_T2", "LETTER_TAX_INSTALMENTS"), "ORDERED")}
    # preliminary, adjusted and final to the cent
    n = None
    assert [(m, x[0], x[1], *x[2:6]) for m, x in marked(w, "ADJUSTED_TRIAL_BALANCE", "Trial balance")] == [
        ("H", "A", "Cash", n, n, n, n), ("", "1010", "Chequing", c("74160"), 0, 0, c("74160")), ("S", "", "Total Cash", c("74160"), 0, 0, c("74160")),
        ("H", "K", "Shareholders and related parties", n, n, n, n), ("", "2400", "Due to shareholder", c("2500"), 0, 0, c("2500")), ("S", "", "Total Shareholders and related parties", c("2500"), 0, 0, c("2500")),
        ("H", "M", "Accounts payable and accrued liabilities", n, n, n, n), ("", "2000", "Accounts payable", 0, c("-250"), 0, c("-250")), ("S", "", "Total Accounts payable and accrued liabilities", 0, c("-250"), 0, c("-250")),
        ("H", "N", "Taxes", n, n, n, n), ("", "2210", "GST/HST", c("-7670"), 0, 0, c("-7670")), ("S", "", "Total Taxes", c("-7670"), 0, 0, c("-7670")),
        ("H", "S", "Share capital", n, n, n, n), ("", "3500", "Common shares", c("-10000"), 0, 0, c("-10000")), ("S", "", "Total Share capital", c("-10000"), 0, 0, c("-10000")),
        ("H", "10", "Revenue", n, n, n, n), ("", "4000", "Consulting revenue", c("-60000"), 0, 0, c("-60000")), ("S", "", "Total Revenue", c("-60000"), 0, 0, c("-60000")),
        ("H", "30", "Expenses", n, n, n, n), ("", "5900", "Bank charges", c("10"), c("250"), 0, c("260")), ("", "5300", "Software and services", c("1000"), 0, 0, c("1000")), ("S", "", "Total Expenses", c("1010"), c("250"), 0, c("1260")),
        ("T", "", "Total of all accounts", 0, 0, 0, 0), ("T", "", "Net income", c("58990"), c("-250"), 0, c("58740"))]
    assert sheet(w, "ADJUSTED_TRIAL_BALANCE", "Adjusting entries") == [["AJE 1", "2026-12-31", "5900", "aje_1", "Not in the ledger, added here", c("250"), n, "Accounting fee of the year"], ["AJE 1", "2026-12-31", "2000", "aje_1", "Not in the ledger, added here", n, c("250"), ""]]
    assert any("No trial balance of the last day of the year before" in x for x in newest(w, "ADJUSTED_TRIAL_BALANCE")[2]["notes"])


# R-094 (12.2, 12.5), R-097 (12.12)
def test_the_financial_statements_hold_the_same_net_income_and_balance(cw):
    w = cw
    assert [x["name"] for x in newest(w, "FINANCIAL_STATEMENTS")[2]["sheets"]] == ["Cover", "Contents", "Compilation report", "Balance sheet", "Income and retained earnings", "Note 1"]
    assert [(m, x[0], x[1]) for m, x in marked(w, "FINANCIAL_STATEMENTS", "Balance sheet")] == [
        ("H", "Assets", None), ("H", "Current assets", None), ("", "Cash", c("74160")), ("S", "Total current assets", c("74160")), ("T", "Total assets", c("74160")),
        ("H", "Liabilities", None), ("H", "Current liabilities", None), ("", "Due to shareholders and related parties", c("-2500")), ("", "Accounts payable and accrued liabilities", c("250")), ("", "Taxes payable", c("7670")),
        ("S", "Total current liabilities", c("5420")), ("S", "Total liabilities", c("5420")),
        ("H", "Shareholders' equity", None), ("", "Share capital", c("10000")), ("", "Retained earnings", c("58740")), ("S", "Total shareholders' equity", c("68740")), ("T", "Total liabilities and shareholders' equity", c("74160"))]
    assert [(m, x[0], x[1]) for m, x in marked(w, "FINANCIAL_STATEMENTS", "Income and retained earnings")] == [
        ("H", "Revenue", None), ("", "Consulting revenue", c("60000")), ("S", "Total revenue", c("60000")), ("H", "Expenses", None), ("", "Bank charges", c("260")), ("", "Software and services", c("1000")), ("S", "Total expenses", c("1260")),
        ("S", "Income before income taxes", c("58740")), ("", "Income taxes", 0), ("T", "Net income", c("58740")),
        ("H", "Retained earnings", None), ("", "Balance at the beginning of the year", 0), ("", "Net income of the year", c("58740")), ("", "Dividends", 0), ("T", "Balance at the end of the year", c("58740"))]
    note, report = words(w, "FINANCIAL_STATEMENTS", "Note 1"), words(w, "FINANCIAL_STATEMENTS", "Compilation report")
    assert "- accounts payable and accrued liabilities;" in note and "- amounts due to and from shareholders and related parties." in note and "inventories" not in note
    assert "Compilation Engagement Report" in report and "CSRS) 4200" in report and "December 31, 2026" in report and "{" not in note + report
    # one net income in the trial balance, the statements, Schedule 125 and the first line of Schedule 1
    s1, s125 = sheet(w, "T2_RETURN", "Schedule 1"), form(w, "Schedule 125")
    assert (s1[0][1], s1[0][3], s125["9999"], s125["8299"], s125["9368"]) == ("Net income or loss after tax and extraordinary items", c("58740"), c("58740"), c("60000"), c("1260"))
    s100 = form(w, "Schedule 100")
    assert (s100["2599"], s100["3499"], s100["3620"], s100["3640"], s100["3849"]) == (c("74160"), c("5420"), c("68740"), c("74160"), c("58740"))
    assert [x[:5] for x in sheet(w, "SHAREHOLDER_ADVANCES", "Shareholder advances")] == [[None, "2400 Due to shareholder", None, None, None], ["2026-01-01", "Opening balance", None, None, 0], ["2026-08-03", "Pat pays in", None, c("500"), c("-500")],
                                                                                          ["2026-09-01", "Advance to Pat", c("3000"), None, c("2500")], ["2026-12-31", "Closing balance", c("3000"), c("500"), c("2500")]]


# R-095 (12.23): taxable income 58,740.00, all of it active income of a Canadian-controlled private corporation in Ontario
def test_the_tax_of_the_return_and_the_letter_that_says_what_to_pay(cw):
    w = cw
    p = form(w, "Return pages 4 to 9")
    assert {k: p[k] for k in ("400", "410", "426", "430", "550", "608", "638", "700", "712", "760", "770", "784", "840")} == {
        "400": c("58740.00"), "410": c("500000.00"), "426": c("500000.00"), "430": c("11160.60"), "550": c("22321.20"), "608": c("5874.00"), "638": 0, "700": c("5286.60"), "712": 0, "760": c("1583.57"), "770": c("6870.17"), "784": 0, "840": 0}
    assert owed(w) == c("6870.17")
    s5 = form(w, "Schedule 5")
    assert (s5["270"], s5["402"]) == (c("6755.10"), c("5171.53"))  # 11.5 %; the deduction holds two rates: 3.2 % to 30 June, 2.2 % from 1 July, by days
    text = words(w, "LETTER_T2")
    assert "June 30, 2027" in text and "March 31, 2027" in text and "January 1, 2026" in text and "{" not in text
    assert sheet(w, "LETTER_T2", "Amounts") == [["Total tax of the year, federal and Ontario", c("6870.17")], ["Less dividend refund", 0], ["Less instalments and payments on record", 0], ["Balance to pay", c("6870.17")]]
    # 5,286.60 of federal tax stands above 3,000.00, 1,583.57 of Ontario tax does not: four parts of the federal tax; 30 September is a holiday of the CRA
    text = words(w, "LETTER_TAX_INSTALMENTS")
    assert "The federal tax is above $3,000. The provincial tax is not, in this year or the year before, and is left out." in text and "The company meets the conditions for quarterly payments." in text
    assert sheet(w, "LETTER_TAX_INSTALMENTS", "Instalments") == [[1, "2027-03-31", c("1321.65")], [2, "2027-06-30", c("1321.65")], [3, "2027-10-01", c("1321.65")], [4, "2027-12-31", c("1321.65")]]


# R-097 (12.9)
def test_the_hst_papers_and_letters_take_their_days_and_amounts_from_the_records(cw):
    w = cw
    copy = {x[0]: x[2] for x in sheet(w, "GST_WORKING_COPY", "Period to 2026-12-31")}
    assert (copy["101"], copy["103"], copy["105"], copy["106"], copy["108"], copy["109"], copy["115"]) == (c("60000"), c("7800"), c("7800"), c("130"), c("130"), c("7670"), c("7670"))
    assert sheet(w, "GST_WORKING_COPY", "Period to 2026-12-31")[0][1] == "Reporting period from 2026-01-01 to 2026-12-31, due 2027-03-31"
    assert sheet(w, "LETTER_HST_PAYMENT", "Amounts") == [["2026-01-01", "2026-12-31", c("7670"), 0, c("7670"), "2027-03-31"]]
    assert sheet(w, "HST_INSTALMENT_INSTRUCTIONS", "Payments") == [["2027-03-31", "2027-04-30", c("1917.50")], ["2027-06-30", "2027-07-31", c("1917.50")], ["2027-09-30", "2027-10-31", c("1917.50")], ["2027-12-31", "2028-01-31", c("1917.50")]]
    one, two = words(w, "HST_INSTALMENT_INSTRUCTIONS"), words(w, "LETTER_HST_INSTALMENTS")
    assert "$7,670.00" in one and "December 31, 2026" in one and "$7,670.00 in total, in four quarterly payments of $1,917.50" in two and "{" not in one + two
    assert sheet(w, "COURTESY_LETTER", "Dividends") == [["No dividend on record", None, None, "", None, ""]]


# R-097 (12.12), R-139 (19.5): the firm, and texts that hold no typed amount or day
def test_the_firm_and_the_texts_of_the_letters(cw):
    w, i, bk = cw, cw["inst"], cw["bk"]
    assert i.call(bk.owner, "cpa_firm_set", company_id=bk.cid, firm="Harbour Accounting")["code"] == "E-CONFIRM-PERSON"
    assert refused(w, "cpa_firm_set", email="not an address") == ("E-INPUT-TEXT", "email") and refused(w, "cpa_firm_set", phone="call me") == ("E-INPUT-TEXT", "phone")
    r = web(w, "cpa_firm_set", firm="Harbour Accounting", cpa_name="Robin Example", phone="+1 416 555 0100")
    assert (r["firm"]["firm"], r["firm"]["cpa_name"], r["version"]) == ("Harbour Accounting", "Robin Example", 1)
    r = web(w, "cpa_firm_set", cpa_name="")
    assert (r["firm"]["firm"], "cpa_name" in r["firm"], r["version"], web(w, "cpa_firm_set", firm="Harbour Accounting")["version"]) == ("Harbour Accounting", False, 2, 2)
    # a text: amounts and days stand in places the system fills
    body = next(x for x in listed(w)["letters"] if x["code"] == "HST_PAYMENT")
    assert (body["standard"], body["version"], body["paper"], "table" in body["places"]) == (True, 0, "LETTER_HST_PAYMENT", True)
    for text, code in (("Please pay 7,670.00 now.\n\n{table}", "E-LETTER-AMOUNT"), ("Please pay before March 31.\n\n{table}", "E-LETTER-AMOUNT"), ("Please pay before 2027-03-31.\n\n{table}", "E-LETTER-AMOUNT"), ("Please pay what is due to {who}.\n\n{table}", "E-LETTER-PLACE"),
                       ("Please pay what is due, thank you.", "E-LETTER-PLACE"), ("Please pay what is due: {table} thank you.", "E-LETTER-PLACE")):
        assert refused(w, "letter_text_set", code="HST_PAYMENT", body=text) == (code, "body"), text
    assert refused(w, "letter_text_set", code="POEM", body="Roses are red and so on.") == ("E-INPUT", "code")
    r = web(w, "letter_text_set", code="HST_PAYMENT", body="To {company}\n\nPlease pay what stands here for the year to {year_end}.\n\n{table}\n\n{firm}")
    assert (r["version"], r["standard"]) == (1, False)
    changed = {k for k, v in made(w).items() if v == "ORDERED"}
    assert changed == {"FINANCIAL_STATEMENTS", "ADJUSTED_TRIAL_BALANCE", "SHAREHOLDER_ADVANCES", "T2_RETURN", "GST_WORKING_COPY", *(k for k in TWELVE if k.startswith("LETTER")), "HST_INSTALMENT_INSTRUCTIONS", *FREE_OF_THE_BOOKS}  # the firm stands on each of them
    text = words(w, "LETTER_HST_PAYMENT")
    assert "Please pay what stands here for the year to December 31, 2026." in text and "Harbour Accounting" in text and sheet(w, "FINANCIAL_STATEMENTS", "Cover")[-1] == ["Harbour Accounting"]
    assert "Signature: ____________________________" in words(w, "LETTER_T2")
    # an empty text is the standard one again
    assert web(w, "letter_text_set", code="HST_PAYMENT", body="")["standard"] is True and {k for k, v in made(w).items() if v == "ORDERED"} == {"LETTER_HST_PAYMENT"}
    # the AI writes a text as a proposal; a person confirms it
    d = i.call(bk.owner, "letter_text_set", company_id=bk.cid, code="COURTESY", body="To the lawyer of {company}\n\nThe dividends of the year:\n\n{table}\n\n{firm}")
    assert d.get("ok") and next(x for x in listed(w)["letters"] if x["code"] == "COURTESY")["standard"] is True, d
    assert i.dok(bk.owner, "letter_text_set", company_id=bk.cid, code="COURTESY", body="To the lawyer of {company}\n\nThe dividends of the year:\n\n{table}\n\n{firm}") and next(x for x in listed(w)["letters"] if x["code"] == "COURTESY")["standard"] is False


# R-176 (12.16 to 12.19), R-138 (12.16)
def test_the_ai_names_the_papers_and_what_a_person_chose_stays(cw):
    w = cw
    paper = lambda code, state, reason, fact, kind="PAPER", **p: {"kind": kind, "code": code, "state": state, "reason": reason, "fact": fact, **p}  # noqa: E731
    base = [paper("PAPER_PAYABLES", "NEEDED", "The accounting fee is owed at the end of the year", "ACCOUNT:2000"), paper("COURTESY_LETTER", "NOT_NEEDED", "No dividend was declared in the year", "REGISTER:DIVIDEND"),
            paper("50", "NEEDED", "Every private corporation names its shareholders", "SCHEDULE:50", "SCHEDULE"),
            {"kind": "FREE", "state": "NEEDED", "title": "Advance to the shareholder", "question": "Is the advance repaid within a year?", "accounts": ["2400"], "reason": "An advance stays open at the end of the year", "fact": "ACCOUNT:2400"}]
    bad = lambda i, **p: no(ai(w, "paper_propose", papers=base[:i] + [{**base[i], **p}] + base[i + 1:]))  # noqa: E731
    assert bad(0, code="PAPER_NONE") == ("E-NOT-FOUND", "code", 1) and bad(1, fact="ACCOUNT:9999") == ("E-NOT-FOUND", "fact", 2) and bad(3, accounts=["9999"]) == ("E-NOT-FOUND", "accounts", 4)
    assert bad(0, code="ADJUSTED_TRIAL_BALANCE", state="NOT_NEEDED") == ("E-PAPER-FIXED", "code", 1) and bad(2, code="100", state="NOT_NEEDED") == ("E-PAPER-FIXED", "code", 3) and bad(1, code="PAPER_PAYABLES") == ("E-INPUT", "code", 2)
    assert bad(0, reason="The fee of 250.00 is owed") == ("E-PAPER-FIGURE", "reason", 1) and bad(3, question="Are $ 2,500 repaid?") == ("E-PAPER-FIGURE", "question", 4) and bad(1, reason="no") == ("E-INPUT-TEXT", "reason", 2)
    assert no(ai(w, "paper_propose", papers=[])) == ("E-INPUT", "papers", None)
    assert ai(w, "paper_choose", kind="PAPER", codes=["PAPER_GST"], state="NEEDED", reason="Checked by the CPA")["code"] == "E-CONFIRM-PERSON"
    r = ai(w, "paper_propose", papers=base)
    assert (r["ok"], r["unchanged"], r["items"], r["needed"], r["kept_by_a_person"], r["uncovered"]) == (True, False, 4, 13, 0, [])
    assert ai(w, "paper_propose", papers=list(reversed(base)))["unchanged"] is True
    r = listed(w)
    assert (r["ai"]["current"], needed(r)) == (True, TWELVE[:-1] + ["PAPER_PAYABLES", "Advance to the shareholder"])
    x = r["by"]["PAPER_PAYABLES"]
    assert (x["state"], x["source"], x["reason"], x["fact"]) == ("ADDITIONAL", "AI", "The accounting fee is owed at the end of the year", "ACCOUNT:2000") and (r["s"]["50"]["state"], r["s"]["50"]["source"], r["s"]["50"]["rule"]) == ("NEEDED", "AI", "UNCLEAR")
    # the CPA puts one back, takes one away and answers for an account; a later run of the AI does not undo it
    assert refused(w, "paper_choose", fiscal_year=Y, kind="PAPER", codes=["GST_WORKING_COPY"], state="NOT_NEEDED", reason="The return is filed") == ("E-PAPER-FIXED", "codes")
    assert refused(w, "paper_choose", fiscal_year=Y, kind="PAPER", codes=["PAPER_PAYABLES"], state="NOT_NEEDED") == ("E-INPUT-TEXT", "reason")
    assert web(w, "paper_choose", fiscal_year=Y, kind="PAPER", codes=["COURTESY_LETTER"], state="NEEDED", reason="The lawyer asks for it")["changed"] == 1
    assert web(w, "paper_choose", fiscal_year=Y, kind="PAPER", codes=["PAPER_PAYABLES"], state="NOT_NEEDED", reason="One bill, it is in the entries")["uncovered"] == 1
    assert ai(w, "paper_propose", papers=[{**base[0], "reason": "A bill of the CPA is owed at the end of the year"}, *base[1:]])["kept_by_a_person"] == 2
    r = listed(w)
    x = r["by"]["PAPER_PAYABLES"]
    assert (x["state"], x["source"], x["reason"], bool(x["by"]), bool(x["at"])) == ("NOT_NEEDED", "PERSON", "One bill, it is in the entries", True, True) and r["by"]["COURTESY_LETTER"]["source"] == "PERSON" and [u["account"] for u in r["uncovered"]] == ["2000"]
    assert refused(w, "paper_choose", fiscal_year=Y, kind="ACCOUNT", codes=["5900"], state="NOT_NEEDED", reason="An expense account") == ("E-NOT-FOUND", "codes")
    assert web(w, "paper_choose", fiscal_year=Y, kind="ACCOUNT", codes=["2000"], state="NOT_NEEDED", reason="One bill of the CPA, seen")["uncovered"] == 0
    assert [(a["account"], a["reason"]) for a in listed(w)["answered"]] == [("2000", "One bill of the CPA, seen")]
    # left to the list again
    assert web(w, "paper_choose", fiscal_year=Y, kind="PAPER", codes=["PAPER_PAYABLES"], state="DEFAULT")["changed"] == 1 and listed(w)["by"]["PAPER_PAYABLES"]["source"] == "AI"


# R-093, R-094 (12.8): a further paper and a free one hold the accounts, their entries and what they compare with
def test_a_further_paper_and_a_free_paper_hold_their_accounts_and_entries(cw):
    w = cw
    assert web(w, "paper_choose", fiscal_year=Y, kind="PAPER", codes=["PAPER_GST"], state="NEEDED", reason="Named by the list of accounts")["changed"] == 1
    assert made(w, "PAPER_GST", "PAPER_PAYABLES", "Advance to the shareholder") == {"PAPER_GST": "ORDERED", "PAPER_PAYABLES": "ORDERED", "Advance to the shareholder": "ORDERED"}
    assert [(m, x[0], x[1], x[3], x[4], x[5]) for m, x in marked(w, "PAPER_PAYABLES", "Accounts")] == [("", "2000", "Accounts payable", 0, c("-250"), c("-250")), ("T", "", "Total", 0, c("-250"), c("-250"))]
    assert [(x[0], x[1], x[2], x[4], x[5], x[6]) for x in sheet(w, "PAPER_PAYABLES", "Entries")] == [("2000", "2026-12-31", "Accounting fee of the year", None, c("250"), "Entry of the CPA, not in the ledger")]
    name, folder, spec, sheets = newest(w, "FREE_PAPER", "Advance to the shareholder")
    assert (name, folder, spec["head"]["title"]) == ("P40 Paper 2026 Advance to the shareholder v1", "40-CPA-Worksheets/2026", "Advance to the shareholder")
    assert "Is the advance repaid within a year?" in str(sheets["Question"]) and [(x[1], x[4], x[5]) for x in sheets["Entries"]] == [("2026-08-03", None, c("500")), ("2026-09-01", c("3000"), None)]
    gst = newest(w, "PAPER_GST")[3]
    assert [(x[0], x[5]) for x in gst["Accounts"]] == [("2210", c("-7670")), ("", c("-7670"))] and "Reconciliation" in gst


# R-202: what an AI wrote as its reason stays with those who keep the books
def test_a_client_sees_the_papers_without_the_words_of_the_ai(cw):
    w, i, bk = cw, cw["inst"], cw["bk"]
    name = i.sql("SELECT username FROM auth_user WHERE id = %s", [bk.owner["id"]])[0][0]
    i.sql("UPDATE auth_user SET username = 'client:' || username WHERE id = %s", [bk.owner["id"]])
    try:
        r = press(w, "paper_list")
        assert r["ok"] and "facts" not in r and "letters" not in r, r.get("code")
        by = {x["code"]: x for x in r["papers"]}
        assert by["PAPER_PAYABLES"]["source"] == "AI" and not {"reason", "fact"} & set(by["PAPER_PAYABLES"]) and "question" not in by["Advance to the shareholder"] and by["PAPER_GST"]["reason"] == "Named by the list of accounts"
        assert press(w, "paper_choose", kind="PAPER", codes=["PAPER_GST"], state="DEFAULT").get("ok") is False and press(w, "paper_make").get("ok") is False
    finally:
        i.sql("UPDATE auth_user SET username = %s WHERE id = %s", [name, bk.owner["id"]])


# R-093 (12.8), R-176 (12.17), R-099
def test_a_reviewed_year_keeps_its_list_and_a_closed_one_its_papers(cw):
    w, i, bk = cw, cw["inst"], cw["bk"]
    left = [x["code"] for x in web(w, "year_review", fiscal_year=Y)["missing_counts"]]
    assert not {"NOT_RECONCILED", "ACCOUNT_WITHOUT_PAPER", "ACCOUNT_WITHOUT_CODE"} & set(left), left
    pack = lambda: i.sql("SELECT tfai_paper_package(%s, %s, f) FROM tfai_fiscal_period f WHERE f.company_id = %s AND f.end_date = '2026-12-31'", [bk.cid, bk.owner["id"], bk.cid])[0][0]  # noqa: E731
    before = pack()
    assert [x["report"] for x in before] == TWELVE + ["PAPER_GST", "PAPER_PAYABLES", "FREE_PAPER"] and all(x["part"] == "A Papers" and x["output_id"] for x in before), before
    # the press "Reviewed" has its own tests (tests/test_year_identity.py); here the year is reviewed as it stands
    i.sql("INSERT INTO tfai_year_review (company_id, period_id, act, facts_sha256, shown, acted_by_id, acted_at) SELECT f.company_id, f.id, 'REVIEWED', tfai_year_facts(f.company_id, f), '{}', %s, tfai_clock() FROM tfai_fiscal_period f "
          "WHERE f.company_id = %s AND f.end_date = '2026-12-31'", [bk.owner["id"], bk.cid])
    assert listed(w)["stage"] == "REVIEWED"
    assert no(ai(w, "paper_propose", papers=[{"kind": "PAPER", "code": "PAPER_GST", "state": "NOT_NEEDED", "reason": "Not wanted any more", "fact": "SETTING:GST"}])) == ("E-PAPER-REVIEWED", "fiscal_year", None)
    assert refused(w, "paper_choose", fiscal_year=Y, kind="PAPER", codes=["PAPER_GST"], state="DEFAULT") == ("E-PAPER-REVIEWED", "fiscal_year")
    assert not [x for s in ai(w, "ai_steps")["steps"] if s["code"] in ("PAPER_LIST", "PAPER_MAKE") for x in s["items"]]
    assert set(made(w).values()) == {"UNCHANGED"}  # a paper can still be made
    i.sql("INSERT INTO tfai_year_lock (company_id, year_start, year_end, act, note, proof, acted_by_id, acted_at) VALUES (%s, '2026-01-01', '2026-12-31', 'LOCK', 'Synthetic', '{}', %s, now())", [bk.cid, bk.owner["id"]])
    r = listed(w)
    assert (r["stage"], r["by"]["T2_RETURN"]["output"]["version"] > 2) == ("CLOSED", True) and no(press(w, "paper_make"))[0] == "E-YEAR-LOCKED"
    assert [(x["report"], x["output_id"]) for x in pack()] == [(x["report"], x["output_id"]) for x in before]


# ---------------------------------------------------------------- the shop with stock and people
SHOP = [("1010", "Chequing", "Cash and Bank"), ("1300", "Inventory", "Asset"), ("2300", "Payroll remittances payable", "Liability"), ("3500", "Common shares", "Equity"), ("3600", "Retained earnings", "Equity"), ("4000", "Sales", "Income"),
        ("5100", "Cost of goods sold", "Cost of Goods Sold"), ("5000", "Wages", "Operating Expense"), ("5010", "Payroll taxes", "Operating Expense")]
SHOP_CODES = {"1010": "1001", "1300": "1120", "2300": "2627", "3500": "3500", "3600": "3600", "4000": "8000", "5100": "8518", "5000": "9060", "5010": "8622"}
SHOP_ROWS = [("2026-02-01", "Goods bought", {"1300": "6000.00", "1010": "-6000.00"}), ("2026-06-30", "Sales of the half-year", {"1010": "30000.00", "4000": "-30000.00"}), ("2026-06-30", "Goods sold", {"5100": "5000.00", "1300": "-5000.00"}),
             ("2026-07-31", "Payroll July", {"5000": "4000.00", "5010": "300.00", "2300": "-1000.00", "1010": "-3300.00"}), ("2026-08-15", "Payroll remittance", {"2300": "400.00", "1010": "-400.00"})]


@pytest.fixture(scope="module")
def sw(tmp_path_factory, bootstrapped):
    w = company(tmp_path_factory, "shop", SHOP_ROWS, None, None, coa=SHOP, codes=SHOP_CODES)
    later(w)
    # 2025: sales of 20,000.00, goods of 12,000.00 and wages of 5,000.00 left 3,000.00, which stand in the stock
    period(w, "2025-01-01", "2025-12-31")
    trial_balance(w, [], coa=SHOP, end="2025-12-31", extra={"1300": "3000.00", "4000": "-20000.00", "5100": "12000.00", "5000": "5000.00"})
    trial_balance(w, SHOP_ROWS, coa=SHOP, extra={"1300": "3000.00", "3600": "-3000.00"})
    reconcile(w)
    return w


# R-176 (12.16, 12.18)
def test_a_shop_with_stock_and_people_gets_the_papers_for_both(sw):
    w = sw
    r = listed(w)
    assert r["gate"] == [] and [(u["account"], u["paper"]) for u in r["uncovered"]] == [("1300", "PAPER_INVENTORY"), ("2300", "PAPER_PAYROLL")]
    assert {k: x["count"] for k, x in r["by"].items() if x.get("suggested")} == {"PAPER_INVENTORY": 2, "PAPER_PAYROLL": 3} and (r["by"]["SHAREHOLDER_ADVANCES"]["state"], r["by"]["SHAREHOLDER_ADVANCES"]["reason_code"]) == ("NOT_NEEDED", "NO_ACCOUNT")
    assert (r["by"]["HST_INSTALMENT_INSTRUCTIONS"]["reason_code"], r["by"]["GST_WORKING_COPY"]["state"]) == ("NO_INSTALMENTS", "NEEDED")
    p = [{"kind": "PAPER", "code": "PAPER_INVENTORY", "state": "NEEDED", "reason": "The shop holds goods at the end of the year", "fact": "ACCOUNT:1300"}, {"kind": "PAPER", "code": "PAPER_PAYROLL", "state": "NEEDED", "reason": "Wages were paid and a remittance is open", "fact": "ACCOUNT:2300"}]
    assert ai(w, "paper_propose", papers=p)["uncovered"] == []
    r = listed(w)
    facts = {f["key"] for f in r["facts"]}
    assert all(r["by"][k]["state"] == "ADDITIONAL" and r["by"][k]["reason"] and r["by"][k]["fact"] in facts for k in ("PAPER_INVENTORY", "PAPER_PAYROLL"))
    assert made(w, "PAPER_INVENTORY", "PAPER_PAYROLL", "FINANCIAL_STATEMENTS", "ADJUSTED_TRIAL_BALANCE") == dict.fromkeys(("PAPER_INVENTORY", "PAPER_PAYROLL", "FINANCIAL_STATEMENTS", "ADJUSTED_TRIAL_BALANCE"), "ORDERED")
    assert [tuple(x[:6]) for x in sheet(w, "PAPER_INVENTORY", "Accounts")][:2] == [("1300", "Inventory", c("3000"), c("4000"), 0, c("4000")), ("5100", "Cost of goods sold", c("12000"), c("5000"), 0, c("5000"))]
    assert {x[0] for x in sheet(w, "PAPER_PAYROLL", "Accounts")} >= {"2300", "5000", "5010"} and "Reconciliation" in newest(w, "PAPER_PAYROLL")[3]


# R-095 (12.3, 12.5): the year before stands beside the year
def test_the_statements_of_the_shop_show_the_year_before(sw):
    w = sw
    rows = lambda name: [(x[0], x[1], x[2]) for m, x in marked(w, "FINANCIAL_STATEMENTS", name) if m != "H"]  # noqa: E731
    assert rows("Balance sheet") == [("Cash", c("30300"), c("10000")), ("Inventories", c("4000"), c("3000")), ("Total current assets", c("34300"), c("13000")), ("Total assets", c("34300"), c("13000")),
                                     ("Accounts payable and accrued liabilities", c("600"), 0), ("Total current liabilities", c("600"), 0), ("Total liabilities", c("600"), 0), ("Share capital", c("10000"), c("10000")),
                                     ("Retained earnings", c("23700"), c("3000")), ("Total shareholders' equity", c("33700"), c("13000")), ("Total liabilities and shareholders' equity", c("34300"), c("13000"))]
    assert rows("Income and retained earnings") == [("Sales", c("30000"), c("20000")), ("Total revenue", c("30000"), c("20000")), ("Cost of goods sold", c("5000"), c("12000")), ("Total cost of sales", c("5000"), c("12000")), ("Gross profit", c("25000"), c("8000")),
                                                    ("Payroll taxes", c("300"), 0), ("Wages", c("4000"), c("5000")), ("Total expenses", c("4300"), c("5000")), ("Income before income taxes", c("20700"), c("3000")), ("Income taxes", 0, 0), ("Net income", c("20700"), c("3000")),
                                                    ("Balance at the beginning of the year", c("3000"), 0), ("Net income of the year", c("20700"), c("3000")), ("Dividends", 0, 0), ("Balance at the end of the year", c("23700"), c("3000"))]
    cash = next(x for x in sheet(w, "ADJUSTED_TRIAL_BALANCE", "Trial balance") if x[0] == "1010")
    assert cash[2:] == [c("30300"), 0, 0, c("30300"), c("10000"), "203.0"]
    assert "inventories, valued at the lower of cost and net realizable value" in words(w, "FINANCIAL_STATEMENTS", "Note 1") and newest(w, "FINANCIAL_STATEMENTS")[2]["notes"] == []


# ---------------------------------------------------------------- the consultant without HST and without people
@pytest.fixture(scope="module")
def nw(tmp_path_factory, bootstrapped):
    rows = [("2026-03-10", "Fee of Maple Client", {"1010": "20000.00", "4000": "-20000.00"}), ("2026-09-30", "Bank fee", {"5900": "15.00", "1010": "-15.00"})]
    w = company(tmp_path_factory, "consultant", rows, None, None, codes={k: v for k, v in CODES.items() if k != "5900"}, tax={**dict.fromkeys(TAX), **TAX_NONE}, balance=True)
    w["rows"] = rows
    return w


# R-176 (12.16), R-095 (12.13)
def test_a_consultant_without_hst_and_people_gets_neither_and_an_account_without_a_code_holds_the_papers(nw):
    w = nw
    reconcile(w)
    r = listed(w)
    assert needed(r) == ["FINANCIAL_STATEMENTS", "ADJUSTED_TRIAL_BALANCE", "T2_RETURN", "LETTER_T2", "LETTER_TAX_INSTALMENTS", "ENGAGEMENT_LETTERS", "COURTESY_LETTER"]
    assert {r["by"][k]["reason_code"] for k in ("HST_INSTALMENT_INSTRUCTIONS", "LETTER_HST_INSTALMENTS", "LETTER_HST_PAYMENT", "GST_WORKING_COPY")} == {"NO_GST"} and not [x for x in r["papers"] if x.get("suggested")] and r["uncovered"] == []
    facts = {f["key"]: f for f in r["facts"]}
    assert (facts["SETTING:GST"]["value"], facts["SETTING:PAYROLL"]["value"]) == ("NO", "NO")
    assert r["gate"] == [{"code": "ACCOUNT_WITHOUT_CODE", "count": 1, "accounts": ["5900 Bank charges"]}]
    x = press(w, "paper_make", codes=["FINANCIAL_STATEMENTS"])
    assert (no(x), x["items"]) == (("E-PAPER-WAITS", "codes", None), [{"code": "ACCOUNT_WITHOUT_CODE", "count": 1}])
    later(w)
    chart(w, codes=CODES)
    if listed(w)["gate"]:
        reconcile(w)
    assert listed(w)["gate"] == [] and made(w, "FINANCIAL_STATEMENTS") == {"FINANCIAL_STATEMENTS": "ORDERED"}


# R-101 (13.6), R-095 (12.3): after a notice of the CRA the CPA types the entry in, with what it rests on; the system changes no figure by itself
def test_an_entry_typed_in_after_a_notice_of_the_cra(nw):
    w, i, bk, n = nw, nw["inst"], nw["bk"], None
    fee = {"kind": "BOOK", "entry_date": "2026-12-31", "reference": "Notice of assessment 2026", "description": "Interest charged by the CRA", "lines": [{"account": "5900", "debit": "40.00"}, {"account": "2000", "credit": "40.00"}]}
    act = lambda **p: i.web_call(bk.owner, "cpa_adjustment_record", company_id=bk.cid, **p)  # noqa: E731
    enter = lambda **p: act(action="ENTER", **{k: v for k, v in {**fee, **p}.items() if v is not None})  # noqa: E731
    two = lambda debit, credit: [{"account": "5900", "debit": debit}, {"account": "2000", "credit": credit}]  # noqa: E731
    assert [no(enter(**p)) for p in ({"reference": "N"}, {"kind": "OTHER"}, {"entry_date": "soon"}, {"lines": two("40.00", "30.00")}, {"lines": two("40.00", "")}, {"lines": two("40.00", "40.00")[:1]}, {"kind": "TAX_ONLY", "amount": "0.00"})] == [
        ("E-INPUT-TEXT", "reference", None), ("E-INPUT", "kind", None), ("E-INPUT", "entry_date", None), ("E-INPUT", "lines", None), ("E-INPUT", "lines", 2), ("E-INPUT", "lines", None), ("E-INPUT", "amount", None)]
    assert (enter(entry_date="2041-01-01")["code"], enter(lines=[{"account": "9999", "debit": "40.00"}, fee["lines"][1]])["code"]) == ("E-PERIOD-NONE", "E-ACCOUNT-UNMAPPED")
    # an AI only proposes it
    r = i.call(bk.owner, "cpa_adjustment_record", company_id=bk.cid, action="ENTER", **fee)
    assert (r["ok"], r["outcome"], listed(w)["entries"]) == (True, "AWAITING_USER_CONFIRMATION", [])
    r = enter()
    assert (r["ok"], r["outcome"], r["reference"], r["state"], enter()["outcome"]) == (True, "RECORDED", "Notice of assessment 2026", "IDENTIFIED", "UNCHANGED")
    later(w, 1)
    x = enter(kind="TAX_ONLY", lines=None, amount="25.00", reference="Letter of the CRA", description="Penalty of the CRA")
    assert (x["outcome"], x["state"], enter(kind="TAX_ONLY", lines=None, amount="25.00", reference="Letter of the CRA", description="Penalty of the CRA")["outcome"]) == ("RECORDED", "IN_TAX_WORKPAPER", "UNCHANGED")
    r = listed(w)
    assert [(e["no"], e["kind"], e["reference"], e.get("ledger", {}).get("place")) for e in r["entries"]] == [(1, "BOOK", "Notice of assessment 2026", "NOT_IN_LEDGER"), (2, "TAX_ONLY", "Letter of the CRA", None)], r["entries"]
    assert next(a for a in r["chart"] if a["account"] == "5900")["gifi"] == "8715" and r["gate"][0]["code"] == "NOT_RECONCILED"
    reconcile(w)
    assert [(u["account"], u["amount_minor"]) for u in listed(w)["uncovered"]] == [("2000", c("-40.00"))]
    assert made(w, "ADJUSTED_TRIAL_BALANCE", "T2_RETURN") == {"ADJUSTED_TRIAL_BALANCE": "ORDERED", "T2_RETURN": "ORDERED"}
    assert sheet(w, "ADJUSTED_TRIAL_BALANCE", "Adjusting entries") == [["AJE 1", "2026-12-31", "5900", "Notice of assessment 2026", "Not in the ledger, added here", c("40"), n, "Interest charged by the CRA"],
                                                                      ["AJE 1", "2026-12-31", "2000", "Notice of assessment 2026", "Not in the ledger, added here", n, c("40"), ""]]
    s1 = [(v[0], v[1], v[3]) for v in sheet(w, "T2_RETURN", "Schedule 1")]
    assert ("296", "Penalty of the CRA", c("25")) in s1 and ("300", c("19970.00")) in [(v[0], v[2]) for v in s1]  # 20,000.00 less 15.00 and 40.00, plus 25.00
    # taken back with a reason and what it rests on: the books are as before
    for e in listed(w)["entries"]:
        assert act(action="WITHDRAW", adjustment_id=e["adjustment_id"], reason="The CRA cancelled it", evidence="Letter of the CRA")["outcome"] == "WITHDRAWN"
    assert {e["state"] for e in listed(w)["entries"]} == {"WITHDRAWN"} and act(action="WITHDRAW", adjustment_id=x["adjustment_id"], reason="Once more", evidence="Letter")["code"] == "E-STATE-TRANSITION"
    # a year that is filed takes an entry only with a reason
    put(w, "RETURN", type="T2", year=str(Y), state="FILED_BY_CPA", filed="2027-03-01")
    assert listed(w)["stage"] == "FILED" and no(enter())[:2] == ("E-REASON-MISSING", "reason_code")
    assert enter(reason_code="CPA_ENTRY", reason="Interest of the notice")["outcome"] == "RECORDED"


# what a page sends has to pass the list of the web channel (tfai_call_entry_app), or the button does nothing
def test_the_web_channel_takes_every_act_of_the_pages(nw):
    i = nw["inst"]
    sent = {t for f in (Path(__file__).parents[1] / "worker" / "src").glob("*.js") for t in re.findall(r"\bcall\('([a-z_0-9]+)'", f.read_text())}
    said = {t: i.sql("SELECT tfai_call_entry_app(%s::jsonb, %s, %s) ->> 'code'", [json.dumps(binding_of(i)), "0" * 64, t])[0][0] for t in sorted(sent)}
    assert {"cpa_adjustment_record", "coa_gifi_set", "paper_make", "year_review_set"} <= sent and {t: x for t, x in said.items() if x != "E-WEB-SESSION"} == {}


# ---------------------------------------------------------------- the files
# R-094, R-097 (12.2, 12.12, 12.15): the script of the desk prints every paper of the three companies; each page says that it is a draft, no row is lost, and each workbook opens
def test_every_paper_is_printed_with_its_draft_words_on_each_page(cw, sw, nw, tmp_path):
    specs = [{"report": r[0], "name": r[1], "spec": r[2], "totals": r[3]} for w in (cw, sw, nw) for r in w["inst"].sql("SELECT report, name, spec, totals FROM tfai_output WHERE spec ->> 'layout' IN ('PAPER', 'LETTER') ORDER BY requested_at, id")]
    assert {x["report"] for x in specs} >= {*TWELVE, "PAPER_GST", "PAPER_INVENTORY", "FREE_PAPER"}
    given, parts = tmp_path / "specs.json", tmp_path / "parts.json"
    given.write_text(json.dumps(specs))
    out = run_node({**os.environ, "TFAI_PAPER_SPECS": str(given), "TFAI_PAPER_PARTS": str(parts)}, "test/papers_print.test.mjs")
    assert "\u2139 fail 0" in out and "\u2139 skipped 0" in out and "\u2139 pass 6" in out, out[-3000:]
    made_of = json.loads(parts.read_text())
    assert made_of and all(ElementTree.fromstring(x.encode()) is not None for x in made_of.values())


# ---------------------------------------------------------------- one company, and the way back
def test_the_papers_of_one_company_are_never_those_of_another_and_the_way_back_keeps_them(cw, tmp_path_factory, bootstrapped):
    w, i = cw, cw["inst"]
    stranger = i.user("paper-stranger")
    for tool, p in (("paper_list", {}), ("paper_make", {}), ("paper_choose", {"kind": "PAPER", "codes": ["PAPER_GST"], "state": "DEFAULT"}), ("tax_compare", {}), ("tax_difference_explain", {"lines": ["T2 700"], "reason": ""}), ("cpa_firm_set", {"firm": "Other"})):
        r = i.web_call(stranger, tool, company_id=w["bk"].cid, **({} if tool == "cpa_firm_set" else {"fiscal_year": Y}), **p)
        assert (r["ok"], r["code"]) == (False, "E-NOT-FOUND"), (tool, r)
    here = (_functions(i), _head(i))
    res = i.manage("migrate", "--database", "operator", "banking", "0063_reconcile", check=False)
    assert res.returncode != 0 and "E-PAPER-HISTORY" in res.stdout + res.stderr
    i.manage("migrate", "--database", "operator", "--noinput")
    assert (_functions(i), _head(i)) == here
    j = company(tmp_path_factory, "paperback", (), None, None)["inst"]
    there = (_functions(j), _head(j))
    j.manage("migrate", "--database", "operator", "banking", "0063_reconcile")
    assert _head(j) == 77 and j.sql("SELECT to_regclass('public.tfai_paper_event') IS NULL AND to_regprocedure('public.tfai_paper_make_do(uuid,bigint,jsonb)') IS NULL") == [(True,)]
    j.manage("migrate", "--database", "operator", "--noinput")
    assert (_functions(j), _head(j)) == there
