# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 5 (TFAI-DEC-NEXT-004; TFAI-NVR-002 R-086 to R-092, R-175, R-193; schema head 77): the reconciliation of a fiscal year with its
ledger, the report of the differences, the reasons a person gives and an AI proposes, and the interim view. The books, the bank and the papers
of three companies are invented; every expected figure is worked out here by hand. Synthetic data only."""
import pytest

from .step5_world import COA, Y, company, later, ledger, statement, trial_balance
from .test_statement_accept import PAPERS, read, reasons, verify
from .test_wp05_chain import new_account
from .test_wp06_cpa import pdf_reading, record
from .test_wp12_desk import _functions, _head
from .test_wp13_invoices import buy, refused, run, sell, web

FEE = [("aje_1.date", "2026-12-31"), ("aje_1.description", "Bank fee of December"), ("aje_1.line.1.account_code", "5900"), ("aje_1.line.1.debit", "30.00"), ("aje_1.line.2.account_code", "1010"), ("aje_1.line.2.credit", "30.00")]


def c(v):
    return round(float(v) * 100)


def shown(w, **p):
    return web(w, "reconcile_list", fiscal_year=Y, **p)


def items(r, source=None):
    return {x["key"]: x for x in r["items"] if source in (None, x["source"])}


def short(r):
    """Each item that is no part of another one: source, group, rule, text, amount of the paper, amount of the ledger."""
    return sorted((x["source"], "EXPLAINED" if x["state"] == "EXPLAINED" else x["group"], x["code"], x.get("text"), x.get("amount"), x.get("ledger")) for x in r["items"])


def one(r, source, code):
    x = [i for i in r["items"] if (i["source"], i["code"]) == (source, code)]
    assert len(x) == 1, (source, code, [(i["source"], i["code"], i.get("text")) for i in r["items"]])
    return x[0]


def both_sides(w):
    """The invoices are taken in, and count as accepted (tests/b19_world.py)."""
    run(w, "EXPENSE")
    run(w, "INCOME")


# ---------------------------------------------------------------- a year with one of each difference
BOOKS = [("2026-01-15", "Northwind Office Supply N-1", {"5200": "100.00", "2210": "13.00", "1010": "-113.00"}),
         ("2026-04-10", "Paper Lantern Cafe", {"5400": "45.20", "1010": "-45.20"}),
         ("2026-04-20", "Quarry Tools", {"5200": "60.00", "1010": "-60.00"}),
         ("2026-05-06", "Birch Hosting B-1", {"5300": "118.00", "2210": "13.00", "1010": "-131.00"}),
         ("2026-05-20", "Cedar Print C-1", {"5200": "50.00", "2210": "6.50", "1010": "-56.50"}),
         ("2026-05-21", "Cedar Print C-1", {"5200": "50.00", "2210": "6.50", "1010": "-56.50"}),
         ("2026-06-03", "Aurora Cloud AC-7", {"5300": "1420.00", "2000": "-1420.00"})]
BANK = [("2026-01-15", "NORTHWIND OFFICE SUPPLY", "-113.00"), ("2026-04-10", "PAPER LANTERN CAFE", "-45.20"), ("2026-05-06", "BIRCH HOSTING", "-113.00"), ("2026-05-20", "CEDAR PRINT", "-56.50")]
RIGHT = [BOOKS[0], ("2026-03-02", "Summit Courier S-1", {"5200": "200.00", "2210": "26.00", "2000": "-226.00"}), BOOKS[1],
         ("2026-05-06", "Birch Hosting B-1", {"5300": "100.00", "2210": "13.00", "1010": "-113.00"}), BOOKS[4], BOOKS[6]]


@pytest.fixture(scope="module")
def dw(tmp_path_factory, bootstrapped):
    w = company(tmp_path_factory, "recdiff", BOOKS, BANK, None, rates=(("USD", "2026-06-03", "1.4000"),), balance=True)
    buy(w, "Northwind Office Supply", "113.00", "2026-01-14", number="N-1", subtotal="100.00", tax="13.00")
    buy(w, "Summit Courier", "226.00", "2026-03-02", kind="BILL", number="S-1", subtotal="200.00", tax="26.00", terms="Net 30")
    buy(w, "Birch Hosting", "113.00", "2026-05-05", number="B-1", subtotal="100.00", tax="13.00")
    buy(w, "Cedar Print", "56.50", "2026-05-20", number="C-1", subtotal="50.00", tax="6.50")
    buy(w, "Aurora Cloud", "1000.00", "2026-06-03", kind="BILL", number="AC-7", gst=None, currency="USD")
    both_sides(w)
    return w


# R-088 (11.3 to 11.6), R-193 (11.13)
def test_each_difference_stands_in_its_group_with_both_sides(dw):
    w = dw
    done = web(w, "reconcile_year", fiscal_year=Y)
    r = shown(w)
    assert (r["interim"], r["run"]["run_id"], r["run"]["latest"], r["run"]["current"], r["open"], r["currency"]) == (False, done["run_id"], True, True, [], "CAD")
    assert short(r) == [
        ("BALANCE", "DIFFERS", "BALANCE_ITEMS", "Chequing", c("9672.30"), c("9537.80")),
        ("INVOICES", "DIFFERS", "AMOUNT", "Birch Hosting", c("113.00"), c("131.00")),
        ("INVOICES", "DOCUMENTS_ONLY", "NOT_IN_LEDGER", "Summit Courier", c("226.00"), None),
        ("INVOICES", "LEDGER_ONLY", "NO_DOCUMENT", "Paper Lantern Cafe", None, c("45.20")),
        ("INVOICES", "LEDGER_ONLY", "NO_DOCUMENT", "Quarry Tools", None, c("60.00")),
        ("INVOICES", "OTHER_RATE", "OTHER_RATE", "Aurora Cloud", c("1400.00"), c("1420.00")),
        ("INVOICES", "TWICE", "TWICE", "Cedar Print C-1", c("56.50"), c("113.00"))]
    # each leads to its paper and to its entry
    missing, differs, twice, rate = one(r, "INVOICES", "NOT_IN_LEDGER"), one(r, "INVOICES", "AMOUNT"), one(r, "INVOICES", "TWICE"), one(r, "INVOICES", "OTHER_RATE")
    assert (missing["docs"][0]["number"], bool(missing["docs"][0]["source_id"]), missing["rows"]) == ("S-1", True, [])
    assert (differs["difference"], differs["rows"][0]["day"], differs["docs"][0]["number"]) == (1800, "2026-05-06", "B-1")
    assert [(x["day"], x["amount"]) for x in twice["rows"]] == [("2026-05-20", 5650), ("2026-05-21", 5650)] and twice["difference"] == 5650
    assert (rate["cur"], rate["famt"], rate["rates"], rate["difference"]) == ("USD", 100000, {"paper": "1.4000", "ledger": "1.4200"}, 2000)
    # what the bank account shows of the same thing stands under it, not as a second difference
    assert {x["text"]: [(y["source"], y["code"]) for y in x.get("parts", [])] for x in r["items"] if x["source"] == "INVOICES"} == {
        "Birch Hosting": [("BANK", "AMOUNT")], "Summit Courier": [], "Paper Lantern Cafe": [], "Quarry Tools": [("BANK", "NO_DOCUMENT")], "Aurora Cloud": [], "Cedar Print C-1": [("BANK", "TWICE")]}
    # 9,672.30 at the bank; the ledger holds 18.00 + 56.50 + 60.00 less, all of it named above
    balance = one(r, "BALANCE", "BALANCE_ITEMS")
    assert balance["difference"] == -(1800 + 5650 + 6000) and "rest" not in balance
    assert (r["left"], done["open_differences"], r["groups"]) == (7, 7, {"DIFFERS": 2, "DOCUMENTS_ONLY": 1, "LEDGER_ONLY": 2, "OTHER_RATE": 1, "TWICE": 1, "AGREES": sum(x["agrees"] for x in r["counts"].values())})
    assert [(x["n"], x["agrees"], x["open"], x["with"]) for x in (r["counts"][k] for k in ("BANK", "BALANCE", "INVOICES"))] == [(6, 3, 0, 3), (1, 0, 1, 0), (8, 2, 6, 0)]  # what was booked twice counts once as agreeing and once as the second entry
    # one group and one source at a time; what agrees is listed too
    assert [x["text"] for x in shown(w, group="LEDGER_ONLY")["items"]] == ["Paper Lantern Cafe", "Quarry Tools"]
    assert [(x["source"], x["text"]) for x in shown(w, group="AGREES", source="INVOICES")["items"]] == [("INVOICES", "Northwind Office Supply"), ("INVOICES", "Cedar Print")]
    assert refused(w, "reconcile_list", fiscal_year=Y, group="ALL") == ("E-INPUT", "group")


# R-087: the page shows the content of each report of the ledger, one after the other
def test_the_list_of_the_reports_of_the_ledger_brings_their_first_lines(dw):
    w = dw
    plain, full = web(w, "ledger_papers", fiscal_year=Y), web(w, "ledger_papers", fiscal_year=Y, content=True)
    assert not any("lines" in r for r in plain["reports"]) and {r["kind"] for r in full["reports"]} >= {"GL_DETAIL", "TRIAL_BALANCE"}
    for r in full["reports"]:
        assert r["newer"] or r["lines"] == web(w, "ledger_papers", report_id=r["report_id"])["lines"][:40], r["kind"]
    book = next(r for r in full["reports"] if r["kind"] == "GL_DETAIL")
    assert (len(book["lines"]), book["rows"]) == (18, 18)
    # the side of the ledger of a difference: the entries of one day, as they count
    day = web(w, "ledger_papers", fiscal_year=Y, day="2026-05-20")
    assert (day["fiscal_year"], day["day"], "reports" in day) == (Y, "2026-05-20", False)
    assert sorted((e["account"], e.get("debit", 0), e.get("credit", 0)) for e in day["entries"]) == [("1010", 0, 5650), ("2210", 650, 0), ("5200", 5000, 0)], day["entries"]
    assert web(w, "ledger_papers", day="2026-05-22")["entries"] == [] and refused(w, "ledger_papers", day="May 20") == ("E-INPUT-DATE", "day")


# R-089 (11.9), R-087
def test_an_ai_proposes_a_reason_and_only_a_person_closes_a_difference(dw):
    w, i, bk = dw, dw["inst"], dw["bk"]
    r = shown(w)
    rate, quarry = one(r, "INVOICES", "OTHER_RATE")["key"], next(x["key"] for x in r["items"] if x["text"] == "Quarry Tools")
    ai = lambda tool, **p: i.call(bk.owner, tool, company_id=bk.cid, fiscal_year=Y, **p)  # noqa: E731
    assert ai("difference_propose", keys=[rate], reason_code="RATE_ACCEPTED", reason="The ledger used the rate of the card company")["open_differences"] == 7
    x = one(shown(w), "INVOICES", "OTHER_RATE")
    assert (x["state"], x["said"]["kind"], x["said"]["reason_code"], x["said"].get("by")) == ("PROPOSED", "PROPOSE", "RATE_ACCEPTED", None) and shown(w)["proposed"] == 1
    assert ai("difference_explain", keys=[rate], reason_code="RATE_ACCEPTED")["code"] == "E-CONFIRM-PERSON"
    assert refused(w, "difference_explain", fiscal_year=Y, keys=[quarry], reason_code="RATE_ACCEPTED") == ("E-INPUT", "reason_code")
    assert refused(w, "difference_explain", fiscal_year=Y, keys=[quarry], reason_code="OTHER")[1] == "reason"
    assert refused(w, "difference_explain", fiscal_year=Y, keys=["DOC:none"], reason_code="NO_DOCUMENT") == ("E-NOT-FOUND", "keys")
    # a person accepts the one and says the other in own words
    assert refused(w, "difference_explain", fiscal_year=Y, keys=[quarry], accept=True) == ("E-STATE-TRANSITION", "keys")
    assert web(w, "difference_explain", fiscal_year=Y, keys=[rate], accept=True)["open_differences"] == 6
    assert web(w, "difference_explain", fiscal_year=Y, keys=[quarry], reason_code="OTHER", reason="Tools bought at an auction, nobody gave a receipt")["open_differences"] == 5
    r = shown(w)
    assert {x["text"]: (x["said"]["reason_code"], x["said"]["reason"]) for x in r["items"] if x["state"] == "EXPLAINED"} == {"Aurora Cloud": ("RATE_ACCEPTED", "The ledger used the rate of the card company"), "Quarry Tools": ("OTHER", "Tools bought at an auction, nobody gave a receipt")}
    assert r["groups"]["EXPLAINED"] == 2 and r["left"] == 5
    # the check of the invoices holds the same answer: a person says it once
    assert ("LEDGER_ONLY", "Quarry Tools") not in {(p["code"], p.get("party") or p.get("descr")) for p in run(w, "EXPENSE")["problems"]}
    # taken back, it is open again; the AI does not propose for it a second time by itself
    assert web(w, "difference_explain", fiscal_year=Y, keys=[quarry], withdraw=True)["open_differences"] == 6
    x = next(x for x in shown(w)["items"] if x["text"] == "Quarry Tools")
    assert (x["state"], x["back"]) == ("OPEN", True)
    waits = {s["id"] for q in ai("ai_steps")["steps"] for s in q["items"] if s["what"] == "EXPLAIN_DIFFERENCE"}
    assert quarry not in waits and one(shown(w), "INVOICES", "NOT_IN_LEDGER")["key"] in waits, waits
    assert refused(w, "difference_explain", fiscal_year=Y, keys=[quarry], withdraw=True) == ("E-STATE-TRANSITION", "keys")


# R-090 (11.8), R-091
def test_after_the_correction_the_new_report_says_what_changed_and_the_earlier_one_stays(dw):
    w = dw
    first = shown(w)
    later(w)
    ledger(w, RIGHT)
    trial_balance(w, RIGHT)
    assert shown(w)["run"]["current"] is False  # the ledger changed after the report
    done = web(w, "reconcile_year", fiscal_year=Y)
    r = shown(w)
    # the reason given before stands in the check of the invoices too: the new report takes it over
    assert short(r) == [("INVOICES", "EXPLAINED", "ACCEPTED", "Aurora Cloud", c("1400.00"), c("1420.00")), ("INVOICES", "LEDGER_ONLY", "NO_DOCUMENT", "Paper Lantern Cafe", None, c("45.20"))]
    assert (done["open_differences"], r["left"], r["since"]["new"], r["since"]["changed"]) == (1, 1, 0, 1) and one(r, "INVOICES", "ACCEPTED")["mark"] == "CHANGED"
    assert sorted((x["source"], x["text"]) for x in r["since"]["settled"]) == sorted((x["source"], x["text"]) for x in first["items"] if x["text"] not in ("Aurora Cloud", "Paper Lantern Cafe"))
    assert (r["since"]["run_at"], [x["run_id"] for x in r["runs"]], [x["found"] for x in r["runs"]]) == (first["run"]["run_at"], [done["run_id"], first["run"]["run_id"]], [1, 7])
    # the earlier report is still there as it was
    old = shown(w, run_id=first["run"]["run_id"])
    assert (old["run"]["latest"], set(items(old))) == (False, set(items(first)))
    assert refused(w, "reconcile_list", fiscal_year=Y, run_id="00000000-0000-0000-0000-000000000000") == ("E-NOT-FOUND", "run_id")
    # the reason for the last one: 0 differences
    assert web(w, "difference_explain", fiscal_year=Y, keys=[one(r, "INVOICES", "NO_DOCUMENT")["key"]], reason_code="NO_DOCUMENT")["open_differences"] == 0
    assert shown(w)["left"] == 0
    log = [x[0] for x in w["inst"].sql("SELECT text FROM tfai_event_log WHERE company_id = %s AND text LIKE 'Fiscal year 2026%%' ORDER BY id", [w["bk"].cid])]
    assert log[0].startswith("Fiscal year 2026 reconciled with the ledger: ") and log[0].endswith("7 differences open.") and "Fiscal year 2026: 1 differences explained." in log, log


# ---------------------------------------------------------------- a year that agrees, but for one entry of the CPA
CLEAN = [("2026-02-10", "Granite Legal G-1", {"5200": "265.49", "2210": "34.51", "1010": "-300.00"}), ("2026-03-10", "Granite Legal G-1", {"5200": "234.51", "2210": "30.49", "1010": "-265.00"}),
         ("2026-03-05", "Northwind Office Supply N-10", {"5200": "100.00", "2210": "13.00", "1010": "-113.00"}), ("2026-03-21", "Northwind Office Supply credit N-11", {"5200": "-20.00", "2210": "-2.60", "1010": "22.60"}),
         ("2026-07-02", "Acme Industrial 2001", {"1010": "1130.00", "4000": "-1000.00", "2210": "-130.00"})]
CLEAN_BANK = [("2026-02-10", "GRANITE LEGAL LLP", "-300.00"), ("2026-03-10", "GRANITE LEGAL LLP", "-265.00"), ("2026-03-05", "NORTHWIND OFFICE SUPPLY", "-113.00"), ("2026-03-21", "NORTHWIND OFFICE SUPPLY", "22.60"),
              ("2026-07-02", "ACME INDUSTRIAL 2001", "1130.00"), ("2026-12-31", "MONTHLY FEE", "-30.00")]


@pytest.fixture(scope="module")
def ow(tmp_path_factory, bootstrapped):
    w = company(tmp_path_factory, "recok", CLEAN, CLEAN_BANK, None, balance=True)
    buy(w, "Granite Legal LLP", "565.00", "2026-02-08", kind="BILL", number="G-1", subtotal="500.00", tax="65.00", terms="Net 30")
    buy(w, "Northwind Office Supply", "113.00", "2026-03-05", kind="BILL", number="N-10", subtotal="100.00", tax="13.00")
    buy(w, "Northwind Office Supply", "-22.60", "2026-03-20", kind="BILL", number="N-11", subtotal="-20.00", tax="-2.60", lines=[("Returned toner", "-20.00")])
    sell(w, "Acme Industrial", "1130.00", "2026-06-30", "2001", tax="130.00", subtotal="1000.00")
    both_sides(w)
    return w


# R-090 (11.7), R-091 (11.10), R-086 (11.2)
def test_an_adjusting_entry_explains_the_balance_and_then_nothing_differs(ow):
    w, inst = ow, ow["inst"]
    assert web(w, "reconcile_year", fiscal_year=Y)["open_differences"] == 2
    r = shown(w)
    assert [(x["source"], x["code"], x.get("amount"), x.get("ledger")) for x in r["items"]] == [("BANK", "NOT_IN_LEDGER", -3000, None), ("BALANCE", "BALANCE_ITEMS", c("10444.60"), c("10474.60"))]
    # the invoice in two parts and the one with a credit note agree by their sums
    assert sorted((x["number"], x["amount"]) for x in shown(w, group="AGREES", source="INVOICES")["items"]) == [("2001", 113000), ("G-1", 56500), ("N-10", 11300), ("N-11", -2260)]
    w["src"], w["rec"] = pdf_reading(w["bk"], FEE, kind="OTHER", label="cpa-fee")
    assert record(w, locator="aje_1", kind="BOOK")["ok"]
    assert shown(w)["run"]["current"] is False
    assert web(w, "reconcile_year", fiscal_year=Y)["open_differences"] == 0
    r = shown(w)
    assert [(x["source"], x["state"], x["code"], [e["no"] for e in x["entries"]], x["difference"], x["mark"]) for x in r["items"]] == [
        ("BANK", "EXPLAINED", "ADJUSTING_ENTRY", [1], 3000, "CHANGED"), ("BALANCE", "EXPLAINED", "ADJUSTING_ENTRY", [1], 3000, "CHANGED")]
    # 0 differences, with the number of the items compared for each source
    assert (r["left"], {k: (v["n"], v["open"]) for k, v in r["counts"].items() if v["n"]}) == (0, {"BANK": (6, 0), "BALANCE": (1, 0), "INVOICES": (4, 0)})
    assert [(e["no"], e["day"], e["text"], e["amount"]) for e in r["entries"]] == [(1, "2026-12-31", "Bank fee of December", 3000)]
    assert [x["code"] for x in web(w, "year_review", fiscal_year=Y)["missing"] if x["code"] == "NOT_RECONCILED"] == []
    # the entry withdrawn: the report is out of date, and the year cannot be reviewed with it
    later(w)
    trial_balance(w, CLEAN, extra={"5900": "10.00", "1010": "-10.00"})
    assert [(x["code"], x["reason"]) for x in web(w, "year_review", fiscal_year=Y)["missing"] if x["code"] == "NOT_RECONCILED"] == [("NOT_RECONCILED", "OUT_OF_DATE")]
    assert inst.sql("SELECT count(*) FROM tfai_rec_run WHERE company_id = %s", [w["bk"].cid]) == [(2,)]


# R-092 (11.11)
def test_an_invoice_in_the_mailbox_that_is_not_in_the_inbox_is_named(ow):
    w, inst = ow, ow["inst"]
    assert "MAILBOX" not in shown(w)["counts"] or shown(w)["counts"]["MAILBOX"]["n"] == 0
    label = inst.sql("SELECT tfai_mail_label(%s)", [w["bk"].cid])[0][0]
    assert label and label.startswith("@Corp/Invoice/")
    for mid, state, subject, day in (("m-1", "NEW", "Invoice Q-5 of Quill Works", "2026-08-03"), ("m-2", "MOVED", "Taken off", "2026-08-04"), ("m-3", "NEW", "Invoice of the year after", "2027-02-01")):
        inst.sql("INSERT INTO tfai_mail_message (company_id, message_id, state, received_at, sender, subject, found_at) VALUES (%s, %s, %s, %s, 'Quill Works <bill@quill.example>', %s, tfai_clock())", [w["bk"].cid, mid, state, day + " 15:00+00", subject])
    r = shown(w, interim=True)
    x = one(r, "MAILBOX", "MAIL_NEW")
    assert (x["group"], x["state"], x["text"], x["docs"][0]["party"], r["counts"]["MAILBOX"]["n"], r["counts"]["MAILBOX"]["open"]) == ("MAILBOX_ONLY", "OPEN", "Invoice Q-5 of Quill Works", "Quill Works <bill@quill.example>", 2, 1)
    assert "MAILBOX_NOT_READ" in {g["code"] for g in r["gaps"]}


# R-242 (7.25): a paper that was read once holds only what uses it. The investment account stays open, the return belongs to the comparison
def test_an_investment_statement_that_was_read_once_leaves_its_account_open_and_stops_nothing_else(ow):
    w, bk = ow, ow["bk"]
    later(w, 1)
    values = PAPERS["INVESTMENT_STATEMENT"]
    x = read(bk, values, "8801", kind="INVESTMENT_STATEMENT")
    read(bk, PAPERS["TAX_RETURN"], None, kind="TAX_RETURN")
    gaps = lambda: [(g["name"], g["source_id"]) for g in shown(w)["gaps"] if g["code"] == "INVESTMENT_NOT_CONFIRMED"]  # noqa: E731
    assert shown(w)["open"] == [] and web(w, "reconcile_year", fiscal_year=Y)["counts"]["BANK"]["n"] == 6
    assert gaps() == [("*8801", x["sid"])]
    # the second reading agrees: the report is out of date, and the next one names no account
    assert reasons(verify(bk, x, values)) == [] and shown(w)["run"]["current"] is False
    web(w, "reconcile_year", fiscal_year=Y)
    assert gaps() == [] and shown(w)["run"]["current"] is True


# ---------------------------------------------------------------- a year that is not confirmed yet
FORTY = [("2026-02-%02d" % (n % 28 + 1), f"Supply {n:02d}", {"5200": f"{10 + n}.00", "1010": f"-{10 + n}.00"}) for n in range(40)]


@pytest.fixture(scope="module")
def pw(tmp_path_factory, bootstrapped):
    w = company(tmp_path_factory, "recopen", FORTY, None, None, lines=False)
    lines = sorted((d, t.upper(), a["1010"]) for d, t, a in FORTY)
    w["st"] = [statement(w, w["bk"].acct, [x for x in lines if x[0] <= "2026-02-27"], "10000.00", "2026-01-01", "2026-02-27")]
    rest = [x for x in lines if x[0] > "2026-02-27"]
    assert len(rest) == 1
    w["st"].append(statement(w, w["bk"].acct, rest, "8857.00", "2026-02-28", "2026-12-31"))
    both_sides(w)
    return w


# R-086 (11.1), R-175 (11.12)
def test_a_year_with_open_confirmations_is_not_reconciled_and_the_interim_view_says_how_much_waits(pw):
    w, i, bk = pw, pw["inst"], pw["bk"]
    r = shown(w)
    assert (r["items"], r.get("run"), r["runs"], r["open_count"]) == ([], None, [], 40)
    assert [(x["code"], x["count"]) for x in r["open"]] == [("LINES_UNCONFIRMED", 39), ("LINES_UNCONFIRMED", 1)] and {x["statement_id"] for x in r["open"]} == {s["statement_id"] for s in w["st"]}
    marks = {s["statement_id"]: [] for s in w["st"]}
    for x in web(w, "line_confirm_list", **{"from": "2026-01-01", "to": "2026-12-31"})["lines"]:
        marks[x["statement_id"]].append(x["mark"])
    big, small = (marks[s["statement_id"]] for s in w["st"])
    assert web(w, "line_confirm", statements=[{"statement_id": w["st"][0]["statement_id"], "lines": " ".join(big[:-1])}])["lines"] == 38
    # two of forty are open: nothing is compared for good, and each point leads to its statement
    no = i.web_call(bk.owner, "reconcile_year", company_id=bk.cid, fiscal_year=Y)
    assert (no["ok"], no["code"], no["items"]) == (False, "E-REC-OPEN", [{"code": "LINES_UNCONFIRMED", "count": 2}])
    r = shown(w, interim=True)
    assert (r["interim"], r["open_count"], r.get("run")) == (True, 2, None)
    assert len(shown(w, interim=True, group="AGREES", source="BANK")["items"]) == 40 and sum(bool(x.get("open")) for x in shown(w, interim=True, group="AGREES", source="BANK")["items"]) == 2
    assert i.sql("SELECT count(*) FROM tfai_rec_run WHERE company_id = %s", [bk.cid]) == [(0,)]
    # other work goes on
    buy(w, "Meadow Paper", "20.00", "2026-06-01", number="MP-1", gst=None)
    # confirmed, the year is reconciled
    assert web(w, "line_confirm", statements=[{"statement_id": w["st"][0]["statement_id"], "lines": big[-1]}, {"statement_id": w["st"][1]["statement_id"], "lines": small[0]}])["lines"] == 2
    i.sql("UPDATE tfai_invoice_mark SET mark = 'WAITING', note = 'Synthetic note' WHERE company_id = %s", [bk.cid])  # nobody has reviewed the invoice yet
    assert [(x["code"], x["count"]) for x in shown(w)["open"]] == [("INVOICES_WAITING", 1)]
    i.sql("UPDATE tfai_invoice_mark SET mark = 'ACCEPTED', note = NULL WHERE company_id = %s", [bk.cid])
    both_sides(w)
    # a paper that is only kept for reference holds nothing, although nobody confirmed its reading
    pdf_reading(bk, [("title", "Synthetic reference")], kind="OTHER", confirm=False, label="reference")
    assert shown(w)["open"] == []
    # an invoice dated before the first fiscal year belongs to no year: it waits in the review and holds none
    first = i.sql("SELECT min(start_date)::text FROM tfai_fiscal_period WHERE company_id = %s AND status <> 'WITHDRAWN'", [bk.cid])[0][0]
    src, _ = buy(w, "Juniper Domains", "12.00", f"{int(first[:4]) - 1}-05-02", number="JD-1", gst=None, confirm=False)
    assert src and shown(w)["open"] == []
    done = web(w, "reconcile_year", fiscal_year=Y)
    assert done["counts"]["BANK"] == {"n": 40, "groups": {"AGREES": 40}}


# R-088
def test_a_bank_account_is_linked_with_its_account_in_the_ledger_by_a_person(tmp_path_factory, bootstrapped):
    w = company(tmp_path_factory, "reclink", CLEAN[:1], CLEAN_BANK[:1], None, link=False)
    i, bk = w["inst"], w["bk"]
    both_sides(w)
    r = shown(w)
    assert [(x["code"], x["account_id"]) for x in r["open"]] == [("BANK_ACCOUNT_NOT_LINKED", bk.acct)] and "1010" in {x["account"] for x in r["choices"]}
    assert i.call(bk.owner, "ledger_account_link", company_id=bk.cid, account_id=bk.acct, ledger_account="1010")["code"] == "E-CONFIRM-PERSON"
    assert refused(w, "ledger_account_link", account_id=bk.acct, ledger_account="9999") == ("E-NOT-FOUND", "ledger_account")
    assert web(w, "ledger_account_link", account_id=bk.acct, ledger_account="1010")["ledger_account"] == "1010"
    assert refused(w, "ledger_account_link", account_id=w["card"], ledger_account="1010") == ("E-LEDGER-ACCOUNT-USED", "ledger_account")
    assert shown(w)["open"] == [] and web(w, "reconcile_year", fiscal_year=Y)["counts"]["BANK"]["groups"] == {"AGREES": 1}


def entry(w, no, day, text, **lines):
    """One entry of the CPA with its own report, recorded by a person. lines: account and signed amount, debit positive."""
    v = [(f"aje_{no}.date", day), (f"aje_{no}.description", text)]
    for n, (acct, amount) in enumerate(lines.items(), 1):
        v += [(f"aje_{no}.line.{n}.account_code", acct[1:]), (f"aje_{no}.line.{n}.{'credit' if amount.startswith('-') else 'debit'}", amount.lstrip("-"))]
    _, rec = pdf_reading(w["bk"], v, kind="OTHER", label=f"cpa-{no}")
    assert record(w, rec, locator=f"aje_{no}", kind="BOOK")["ok"]


def side(x):
    return {k: x.get(k) for k in ("group", "code", "amount", "ledger", "difference", "adjusted", "rest", "state")} | {"entries": [e["no"] for e in x.get("entries", [])]}


# R-088, R-090 (11.7), finding F1 of the review: ledger and statement agree, and an entry of the CPA moves the bank account away from the statement.
# That is a difference and no explanation: 10,000.00 + 500.00 stand at the bank, 1,000.00 less in the books after the entry
def test_an_entry_of_the_cpa_that_moves_a_bank_balance_off_its_statement_is_a_difference(tmp_path_factory, bootstrapped):
    coa = COA + [("1020", "US dollar account", "Cash and Bank")]
    rows = [("2026-02-10", "Loan from the owner", {"1010": "500.00", "3500": "-500.00"}), ("2026-06-30", "Deposit in US dollars", {"1020": "6900.00", "3500": "-6900.00"})]
    w = company(tmp_path_factory, "recmove", rows, [("2026-02-10", "LOAN FROM OWNER", "500.00")], None, coa=coa, rates=(("USD", "2026-06-30", "1.3800"), ("USD", "2026-12-30", "1.3800")), balance=True)
    usd = new_account(w["bk"], "7788", currency="USD", name="US dollar account")
    statement(w, usd, [("2026-06-30", "DEPOSIT", "5000.00")])
    web(w, "ledger_account_link", account_id=usd, ledger_account="1020")
    both_sides(w)
    open_ = lambda: web(w, "reconcile_year", fiscal_year=Y)["open_differences"]  # noqa: E731
    waits = lambda: [x["reason"] for x in web(w, "year_review", fiscal_year=Y)["missing"] if x["code"] == "NOT_RECONCILED"]  # noqa: E731
    assert (open_(), shown(w)["items"], waits()) == (0, [], [])
    # the clock of the tests stands still: the day decides which entry is number 1
    entry(w, 1, "2026-12-30", "Software of December", a5300="1000.00", a1010="-1000.00")
    assert open_() == 1
    x = one(shown(w), "BALANCE", "BALANCE")
    assert side(x) == {"group": "DIFFERS", "code": "BALANCE", "amount": c("10500"), "ledger": c("9500"), "difference": c("-1000"), "adjusted": c("-1000"), "rest": c("-1000"), "state": "OPEN", "entries": [1]}
    assert waits() == ["DIFFERENCES"]
    # a person says why; one more entry moves the balance again, and the reason of the earlier amount no longer holds
    assert web(w, "difference_explain", fiscal_year=Y, keys=[x["key"]], reason_code="OTHER", reason="The payment left the bank in January")["open_differences"] == 0
    entry(w, 2, "2026-12-31", "Charges of the bank", a5900="70.00", a1010="-20.00", a1020="-50.00")
    assert open_() == 2
    got = {x["account_id"]: side(x) for x in shown(w)["items"]}
    assert got == {w["bk"].acct: {"group": "DIFFERS", "code": "BALANCE", "amount": c("10500"), "ledger": c("9480"), "difference": c("-1020"), "adjusted": c("-1020"), "rest": c("-1020"), "state": "OPEN", "entries": [1, 2]},
                   # 50.00 of 6,900.00 lies within the range of another rate; but the ledger had the right rate, and the entry made the difference
                   usd: {"group": "DIFFERS", "code": "BALANCE", "amount": c("6900"), "ledger": c("6850"), "difference": c("-50"), "adjusted": c("-50"), "rest": c("-50"), "state": "OPEN", "entries": [2]}}


# the same on two neighbouring paths: an entry that books only the invoice does not explain that its payment is missing at the bank, and an entry of
# another fiscal year explains nothing in this one
def test_an_entry_of_the_cpa_explains_only_what_it_books_and_only_in_its_year(tmp_path_factory, bootstrapped):
    w = company(tmp_path_factory, "recentry", [("2026-02-10", "Loan from the owner", {"1010": "500.00", "3500": "-500.00"})],
                [("2026-02-10", "LOAN FROM OWNER", "500.00"), ("2026-05-06", "BIRCH HOSTING", "-226.00"), ("2026-12-30", "MONTHLY FEE", "-30.00")], None, balance=True)
    buy(w, "Birch Hosting", "226.00", "2026-05-05", number="B-9", subtotal="200.00", tax="26.00")
    both_sides(w)

    def report():
        n = web(w, "reconcile_year", fiscal_year=Y)["open_differences"]
        return n, [(x["source"], x["text"], x["state"], x["code"], x["difference"], [p["text"] for p in x.get("parts", [])]) for x in sorted(shown(w)["items"], key=lambda x: (x["source"], x["day"]))]

    waiting = ("BALANCE", "Chequing", "OPEN", "BALANCE_ITEMS", c("256"), [])
    fee = ("BANK", "MONTHLY FEE", "OPEN", "NOT_IN_LEDGER", c("30"), [])
    assert report() == (3, [waiting, fee, ("INVOICES", "Birch Hosting", "OPEN", "NOT_IN_LEDGER", c("-226"), ["BIRCH HOSTING"])])
    # the entry books the cost and what is owed: the invoice is explained, the payment stands open by itself, and with it the balance
    entry(w, 1, "2026-05-06", "Birch Hosting B-9", a5300="200.00", a2210="26.00", a2000="-226.00")
    assert report() == (3, [waiting, ("BANK", "BIRCH HOSTING", "OPEN", "NOT_IN_LEDGER", c("226"), []), fee, ("INVOICES", "Birch Hosting", "EXPLAINED", "ADJUSTING_ENTRY", c("-226"), [])])
    entry(w, 2, "2026-05-06", "Cleared on 6 May", a2000="226.00", a1010="-226.00")
    paid = ("INVOICES", "Birch Hosting", "EXPLAINED", "ADJUSTING_ENTRY", c("-226"), ["BIRCH HOSTING"])
    assert report() == (2, [("BALANCE", "Chequing", "OPEN", "BALANCE_ITEMS", c("30"), []), fee, paid])
    # the fee of 30 December, booked by an entry of the next fiscal year: in this one it is still missing
    w["inst"].sql("INSERT INTO tfai_fiscal_period (company_id, label, start_date, end_date, kind, status, reason, settings_version_no) VALUES (%s, 'FY2027-12-31', '2027-01-01', '2027-12-31', 'REGULAR', 'OPEN', 'REGULAR', 1) ON CONFLICT DO NOTHING", [w["bk"].cid])
    entry(w, 3, "2027-01-04", "Fee of the bank", a5900="30.00", a1010="-30.00")
    assert report() == (2, [("BALANCE", "Chequing", "OPEN", "BALANCE_ITEMS", c("30"), []), fee, paid])
    entry(w, 4, "2026-12-31", "Fee of the bank", a5900="30.00", a1010="-30.00")
    assert report() == (0, [("BALANCE", "Chequing", "EXPLAINED", "ADJUSTING_ENTRY", c("256"), []), ("BANK", "MONTHLY FEE", "EXPLAINED", "ADJUSTING_ENTRY", c("30"), []), paid])


# R-193 (16.12): money in another currency has the rate of the last day of the year; the Bank gave none for it, so the one of the day before counts, with its day.
# 5,000.00 at 1.3700 came in, 6,850.00; at the end they are worth 6,900.00
def test_a_bank_account_in_us_dollars_is_compared_at_the_rate_of_the_last_day(tmp_path_factory, bootstrapped):
    coa, rows = COA + [("1020", "US dollar account", "Cash and Bank")], [CLEAN[0], ("2026-06-30", "Deposit in US dollars", {"1020": "6850.00", "3500": "-6850.00"})]
    w = company(tmp_path_factory, "recusd", rows, CLEAN_BANK[:1], None, coa=coa, rates=(("USD", "2026-06-30", "1.3700"), ("USD", "2026-12-30", "1.3800"), ("USD", "2027-01-04", "1.4500")), balance=True)
    usd = new_account(w["bk"], "7788", currency="USD", name="US dollar account")
    statement(w, usd, [("2026-06-30", "DEPOSIT", "5000.00")])
    web(w, "ledger_account_link", account_id=usd, ledger_account="1020")
    both_sides(w)
    web(w, "reconcile_year", fiscal_year=Y)
    x = one(shown(w), "BALANCE", "OTHER_RATE")
    assert (x["account_id"], x["day"], x["cur"], x["famt"], float(x["rate"]), x["rate_day"], x["amount"], x["ledger"], x["difference"]) == (usd, "2026-12-31", "USD", 500000, 1.38, "2026-12-30", c("6900"), c("6850"), c("-50"))
    # the deposit keeps the rate of its own day
    assert [i["amount"] for i in shown(w, group="AGREES", source="BANK")["items"] if i["amount"] > 0] == [c("6850")]
    # the ledger takes the balance to the rate of the last day
    later(w)
    trial_balance(w, rows, coa=coa, extra={"1020": "50.00", "4000": "-50.00"})
    web(w, "reconcile_year", fiscal_year=Y)
    assert sorted(i["amount"] for i in shown(w, group="AGREES", source="BALANCE")["items"]) == [c("6900"), c("9700")]


# ---------------------------------------------------------------- one company, and the way back
def test_the_report_of_one_company_is_never_that_of_another_and_the_way_back_keeps_a_report(dw, tmp_path_factory, bootstrapped):
    w, i = dw, dw["inst"]
    stranger = i.user("rec-stranger")
    for tool, p in (("reconcile_list", {}), ("reconcile_year", {}), ("difference_explain", {"keys": ["DOC:x"], "reason_code": "NO_DOCUMENT"})):
        r = i.web_call(stranger, tool, company_id=w["bk"].cid, fiscal_year=Y, **p)
        assert (r["ok"], r["code"]) == (False, "E-NOT-FOUND"), (tool, r)
    here = (_functions(i), _head(i))
    res = i.manage("migrate", "--database", "operator", "banking", "0062_credit_note", check=False)
    assert res.returncode != 0 and "E-REC-HISTORY" in res.stdout + res.stderr
    i.manage("migrate", "--database", "operator", "--noinput")
    assert (_functions(i), _head(i)) == here
    j = company(tmp_path_factory, "recback", (), None, None)["inst"]
    there = (_functions(j), _head(j))
    j.manage("migrate", "--database", "operator", "banking", "0062_credit_note")
    assert _head(j) == 76 and j.sql("SELECT to_regclass('public.tfai_rec_run') IS NULL AND to_regprocedure('public.tfai_reconcile_year_do(uuid,bigint,jsonb)') IS NULL") == [(True,)]
    j.manage("migrate", "--database", "operator", "--noinput")
    assert (_functions(j), _head(j)) == there
