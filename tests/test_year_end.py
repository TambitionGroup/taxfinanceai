# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7: the year-end entries of the own books in one press, and the entries of the CPA in them (banking 0068: year_run.sql; R-266 and R-275; criterion
15.36): prepaid and accrued amounts by months or by days, open invoices, bills and bank accounts in a foreign currency at the rate of the last day, what is taken back on
the first day of the next year, a second press that replaces the first set, what stops the press, and what was recorded before the books were kept here. The page has its
tests in worker/test/accounts.test.mjs. Every name, number and amount is made up; every expected value is worked out here by hand."""
import json
from datetime import datetime, timezone

import pytest

from .b19_world import Books
from .coa_seed import NO_CHART
from .platform_world import platform
from .test_bill_papers import acc, owed
from .test_book_accounts import check, one, points, turn
from .test_ledger_book import bank, cr, dr, lock, no_post, post
from .test_owed_entries import paid, staff
from .test_rights import by, me
from .test_sale_papers import NOW, count, customer, invoice, leave, own_year, row
from .test_settle_papers import balance, company, confirm, given, last, money, settle
from .test_trade_records import add, call, faults
from .test_transactions import act, enter, no, out, part, rec, review, reviewed
from .test_wp02_intake import at
from .test_wp05_chain import csv_import, pdf_reading
from .test_wp06_cpa import record
from .test_wp11_calendar import step as run
from .test_wp13_invoices import web
from .test_wp15_registers import made, put

AFTER = datetime(2027, 2, 10, 15, tzinfo=timezone.utc)  # a day on which the fiscal year 2026 is over
CUT = "2026-12-31"
AGAIN = "The year-end entries were worked out again."


@pytest.fixture(scope="module")
def yre(tmp_path_factory, bootstrapped):
    """The installation of these tests. The clock stands still for all of it, so every test sets its day; every test has companies of its own."""
    w = made(tmp_path_factory, "yre", ledger=False, accept=False)
    w["inst"].as_delivered()
    at(w["inst"], NOW)
    web(w, "invoice_series_set", expense="P", income="Tam")
    own_year(w)
    w["inst"].bank_rates(("USD", "2026-06-10", "1.36"), ("USD", CUT, "1.38"), ("USD", "2027-01-15", "1.4"))
    return w


def books(w, name, usd=False):
    """A company whose books of 2026 are kept here, in July 2026."""
    at(w["inst"], NOW)
    n = company(w, name, usd=usd)
    n["name"] = f"CO-{name} Synthetic"
    return n


def next_year(w):
    """The fiscal year 2027 of this company; its books follow the year before."""
    w["inst"].sql("INSERT INTO tfai_fiscal_period (company_id, label, start_date, end_date, kind, status, reason, settings_version_no) VALUES (%s, 'FY2027-12-31', '2027-01-01', '2027-12-31', 'REGULAR', 'OPEN', 'REGULAR', 1)", [w["bk"].cid])
    assert w["inst"].sql("SELECT b.source FROM tfai_book b JOIN tfai_fiscal_period f ON f.company_id = b.company_id AND f.id = b.period_id WHERE b.company_id = %s AND f.end_date = '2027-12-31'", [w["bk"].cid]) == [("OWN",)]


def plan(w):
    return check(w)["year_end"]


def shown(r):
    """The rows by what they are for: amount, the lines as (account, debit, credit), and how they stand against the books."""
    return {x["label"]: (x["what"], x["amount_minor"], [(z["account"]["name"], z.get("debit_minor", 0), z.get("credit_minor", 0)) for z in x["lines"]], x["state"]) for x in r["rows"]}


def press(w, action="YEAR_END", seen=None, **p):
    """The button as the page sends it, with the set that the page showed; the raw answer."""
    return call(w, "book_entries_do", action=action, fiscal_year=2026, **({"seen": seen or plan(w)["sha"]} if action == "YEAR_END" else {}), **p)


def facts(w, number):
    """Day, kind, origin, words and reason of the newest version of an entry."""
    return w["inst"].sql("SELECT entry_date::text, kind, origin, description, reason FROM tfai_entry WHERE company_id = %s AND entry_no = %s ORDER BY version_no DESC LIMIT 1", [w["bk"].cid, number])[0]


def moved(w, account, year):
    """What the entries of one year changed on an account."""
    return int(w["inst"].sql("SELECT coalesce(sum(l.debit_minor - l.credit_minor), 0) FROM tfai_entry e JOIN tfai_entry_line l ON l.company_id = e.company_id AND l.entry_id = e.id "
                             "JOIN tfai_chart_account a ON a.company_id = l.company_id AND a.id = l.account_id WHERE e.company_id = %s AND a.name = %s AND extract(year FROM e.entry_date) = %s AND e.state = 'POSTED' "
                             "AND NOT EXISTS (SELECT 1 FROM tfai_entry x WHERE x.company_id = e.company_id AND x.entry_no = e.entry_no AND x.version_no > e.version_no)", [w["bk"].cid, account, year])[0][0])


def waits(w):
    """How many entries of the year-end are missing, differ or cannot be made: the one point that keeps the year from being marked as reviewed."""
    n = w["inst"].sql("SELECT (x ->> 'count')::int FROM tfai_fiscal_period f CROSS JOIN LATERAL tfai_year_end_points(f.company_id, f) x WHERE f.company_id = %s AND f.end_date = %s", [w["bk"].cid, CUT])
    assert points(w).get("YEAR_END_NOT_BOOKED", 0) == len(n) <= 1
    return n[0][0] if n else 0


def days(first, to, split="MONTHS"):
    return {"from": first, "to": to, "split": split}


# ---------------------------------------------------------------- 1. one press, and one more after a change (R-266, R-275)
# 15.36
def test_one_press_books_the_set_and_the_next_press_replaces_it(yre):
    w = books(yre, "YEA", usd=True)
    policy = enter(w, "OUT", out(w, "2026-03-01", "1200.00", part(w, "Insurance", **{"from": "2026-03-01", "to": "2027-02-28"}), party=add(w, "SUPPLIER", "Granite Insurance")["id"]))
    confirm(w, csv_import(w["bk"], w["usd"], "2026-06-01", "2026-06-30", [("2026-06-10", "WIRE IN", "5000.00")], "0.00", "5000.00")[1])
    assert (balance(w, "Insurance"), balance(w, "US account"), count(w, "tfai_entry")) == (120000, 680000, 2)
    at(w["inst"], AFTER)
    r = plan(w)
    # ten of twelve months belong to 2026; 5,000.00 US dollars at 1.36 stand in the books and are worth 1.38
    assert (r["state"], r["until"], r["stops"], r["carried"]) == ("OPEN", CUT, [], []) and shown(r) == {
        "Granite Insurance": ("PREPAID", 20000, [("Prepaid expenses", 20000, 0), ("Insurance", 0, 20000)], "NEW"),
        "US account": ("BANK", 10000, [("US account", 10000, 0), ("Exchange differences", 0, 10000)], "NEW")}
    a, b = r["rows"]
    assert (a["says"], a["basis"]["used_minor"], a["back"], b["says"], "back" in b) == (
        "Prepaid cost: Granite Insurance, 2026-03-01 to 2027-02-28", 100000, {"day": "2027-01-01", "state": "WAITS"}, "Value at the year-end: USD 5,000.00 at 1.38", False)
    assert {k: b["basis"][k] for k in ("currency", "foreign_minor", "rate", "rate_date", "book_minor", "value_minor")} == {"currency": "USD", "foreign_minor": 500000, "rate": "1.38", "rate_date": CUT, "book_minor": 680000, "value_minor": 690000}
    assert waits(w) == 2
    x = press(w)
    assert (x["outcome"], x["action"], {s[3] for s in shown(x["year_end"]).values()}, [q["entry_no"] for q in x["year_end"]["rows"]], x["year_end"]["sha"]) == ("BOOKED", "YEAR_END", {"SAME"}, [3, 4], r["sha"]) and x["year_end"]["by"]
    assert [balance(w, n) for n in ("Prepaid expenses", "Insurance", "US account", "Exchange differences")] == [20000, 100000, 690000, -10000]
    assert facts(w, 3) == (CUT, "JOURNAL", "PROGRAM", "Prepaid cost: Granite Insurance, 2026-03-01 to 2027-02-28", None) and {k: rec(w, 3)["owner"][k] for k in ("what", "kind")} == {"what": "ACT", "kind": "YEAR_END"}
    assert waits(w) == 0
    # the same page sent twice, and the entry asked for by itself
    assert press(w, seen=r["sha"])["outcome"] == "UNCHANGED" and count(w, "tfai_entry") == 4
    assert no_post(w, entry_no=3, version_no=1, void=True, reason="By hand")[0] == "E-STATE-TRANSITION"
    # the next year is opened: the daily run takes the prepaid amount back on its first day, and not the value of the bank account
    next_year(w)
    assert plan(w)["rows"][0]["back"] == {"day": "2027-01-01", "state": "NEW"}
    for _ in range(2):
        run(w["inst"], "TICK")
        assert count(w, "tfai_entry") == 5
    assert plan(w)["rows"][0]["back"] == {"day": "2027-01-01", "state": "BOOKED", "entry_no": 5}
    assert (facts(w, 5)[:4], last(w, 5)) == (("2027-01-01", "JOURNAL", "PROGRAM", "Taken back on the first day of the year: Prepaid cost: Granite Insurance, 2026-03-01 to 2027-02-28"), (1, "POSTED", [("Prepaid expenses", 0, 20000, None), ("Insurance", 20000, 0, None)]))
    assert ([moved(w, "Insurance", y) for y in (2026, 2027)], balance(w, "Prepaid expenses")) == ([100000, 20000], 0)
    # the bill of the insurance was 1,500.00: 250.00 are prepaid. What the page showed before is refused, and the new set replaces the old one
    seen = plan(w)["sha"]
    assert act(w, policy, "CHANGE", version_no=1, reason="The policy costs more", values={"amount": "1500.00", "parts": [part(w, "Insurance", **{"from": "2026-03-01", "to": "2027-02-28"})]})["outcome"] == "RECORDED"
    assert shown(plan(w))["Granite Insurance"][1::2] == (25000, "CHANGED") and waits(w) == 1
    assert no(press(w, seen=seen)) == ("E-VALUE-CHANGED", "seen")
    assert press(w, reason="The policy costs more")["outcome"] == "BOOKED"
    assert (last(w, 3), last(w, 5), last(w, 4)[0], facts(w, 3)[4]) == ((2, "POSTED", [("Prepaid expenses", 25000, 0, None), ("Insurance", 0, 25000, None)]), (2, "POSTED", [("Prepaid expenses", 0, 25000, None), ("Insurance", 25000, 0, None)]), 1, "The policy costs more")
    assert [moved(w, "Insurance", y) for y in (2026, 2027)] == [125000, 25000] and max(n for n, in w["inst"].sql("SELECT entry_no FROM tfai_entry WHERE company_id = %s", [w["bk"].cid])) == 5
    # the insurance is taken out: nothing asks for its entries any more
    assert act(w, policy, "VOID", reason="Recorded twice")["outcome"] == "RECORDED"
    assert [(q["state"], q["entry_no"]) for q in plan(w)["rows"]] == [("SAME", 4), ("GONE", 3)]
    assert press(w)["outcome"] == "BOOKED" and [last(w, n)[:2] for n in (3, 4, 5)] == [(3, "VOID"), (1, "POSTED"), (3, "VOID")]
    assert ([q["state"] for q in plan(w)["rows"]], balance(w, "Insurance"), balance(w, "Prepaid expenses"), press(w)["outcome"]) == (["SAME"], 0, 0, "UNCHANGED")


def test_the_share_of_a_period_is_worked_out_by_months_or_by_days(yre):
    def share(amount, first, to, split, day=CUT):
        c = {"amount": amount, "from": first, "to": to, **({"split": split} if split else {})}
        return yre["inst"].sql("SELECT tfai_register_deferred(%s::jsonb, %s::date)", [json.dumps(c), day])[0][0]

    assert share(120000, "2026-07-01", "2027-06-30", None) == share(120000, "2026-07-01", "2027-06-30", "DAYS") == 60493  # 184 of 365 days
    assert share(120000, "2026-07-01", "2027-06-30", "MONTHS") == 60000
    assert share(120000, "2026-03-01", "2027-02-28", "MONTHS") == 100000
    assert share(30000, "2026-11-15", "2027-02-14", "MONTHS") == 15484  # one month and 17 of 31 days, of three months
    assert share(30000, "2026-11-15", "2027-02-10", "MONTHS") == 16023  # no whole months: 47 of 88 days
    assert [share(30000, "2026-11-15", "2027-02-14", "MONTHS", d) for d in ("2026-11-14", "2027-02-14", "2027-12-31")] == [0, 30000, 30000]


# ---------------------------------------------------------------- 2. prepaid and accrued amounts of the register (R-266)
def test_accrued_and_prepaid_amounts_of_the_register_are_booked_and_taken_out_again(yre):
    w = books(yre, "YEB")
    put(w, "DEFERRAL", type="ACCRUED_COST", party="Lakeside Accounting", amount="900.00", account="Professional fees", **days("2026-10-01", "2027-01-31"))
    put(w, "DEFERRAL", type="ACCRUED_INCOME", party="Cedar Works", amount="600.00", account="Sales and services", **days("2026-12-01", "2027-01-31"))
    put(w, "DEFERRAL", type="DEFERRED_INCOME", party="Birch Club", amount="1200.00", account="Sales and services", **days("2026-12-01", "2027-11-30"))
    put(w, "DEFERRAL", type="PREPAID", party="Inside the year", amount="500.00", account="Office", **days("2026-02-01", "2026-07-31"))
    rent = {"type": "PREPAID", "party": "Quay Rentals", "amount": "600.00", **days("2026-12-01", "2027-02-28")}
    item = put(w, "DEFERRAL", **rent)
    early = put(w, "DEFERRAL", type="PREPAID", party="Begun before", amount="1200.00", account="Insurance", **days("2025-07-01", "2026-06-30"))
    at(w["inst"], AFTER)
    r = plan(w)
    assert r["stops"] == [{"code": "ACCOUNT", "item_id": item, "type": "PREPAID", "party": "Quay Rentals"}]
    assert [(c["item_id"], c["party"], c["amount_minor"]) for c in r["carried"]] == [(early, "Begun before", 120000)]  # only a person knows what the opening balances hold of it
    x = press(w)
    assert (no(x), x["items"], count(w, "tfai_entry")) == (("E-YEAR-END", "STOPS"), ["ACCOUNT"], 0) and waits(w) == 4
    put(w, "DEFERRAL", item=item, reason="The account was missing", **rent, account="Rent")
    want = {"Lakeside Accounting": ("ACCRUED_COST", 67500, [("Professional fees", 67500, 0), ("Accrued costs", 0, 67500)]),  # three of four months
            "Cedar Works": ("ACCRUED_INCOME", 30000, [("Accrued income", 30000, 0), ("Sales and services", 0, 30000)]),  # one of two
            "Birch Club": ("DEFERRED_INCOME", 110000, [("Sales and services", 110000, 0), ("Income received in advance", 0, 110000)]),  # one of twelve was earned
            "Quay Rentals": ("PREPAID", 40000, [("Prepaid expenses", 40000, 0), ("Rent", 0, 40000)])}  # two of three are still to come
    assert shown(plan(w)) == {k: (*v, "NEW") for k, v in want.items()}
    next_year(w)
    x = press(w)
    assert x["outcome"] == "BOOKED" and shown(x["year_end"]) == {k: (*v, "SAME") for k, v in want.items()} and {q["back"]["state"] for q in x["year_end"]["rows"]} == {"BOOKED"}
    assert (count(w, "tfai_entry"), count(w, "tfai_book_act")) == (8, 8) and [moved(w, "Sales and services", y) for y in (2026, 2027)] == [80000, -80000]
    assert [balance(w, n) for n in ("Accrued costs", "Accrued income", "Income received in advance", "Prepaid expenses")] == [0, 0, 0, 0]
    # the paper of the register says that they are in the books
    spec = w["inst"].sql("SELECT tfai_report_deferrals(f.company_id, 2026, f) FROM tfai_fiscal_period f WHERE f.company_id = %s AND f.end_date = %s", [w["bk"].cid, CUT])[0][0]
    assert sorted(v[5] for v in next(s for s in spec["sheets"] if s["name"] == "Proposed entries")["rows"]) == [f"In the books, transaction {q}" for q in sorted(q["entry_no"] for q in x["year_end"]["rows"])]
    # taken out with a reason, and booked again under the same numbers
    assert faults(press(w, "UNDO")) == {"reason": "Enter the reason, at least 3 characters."}
    x = press(w, "UNDO", reason="The accountant works them out")
    assert (x["outcome"], {q["state"] for q in x["year_end"]["rows"]}, count(w, "tfai_entry"), moved(w, "Sales and services", 2026)) == ("TAKEN_OUT", {"NEW"}, 16, 0)
    assert press(w, "UNDO", reason="Once more")["outcome"] == "UNCHANGED"
    x = press(w)
    assert (x["outcome"], count(w, "tfai_entry"), count(w, "tfai_book_act"), moved(w, "Sales and services", 2026)) == ("BOOKED", 24, 8, 80000)
    assert {(*last(w, n)[:2], facts(w, n)[4]) for n in range(1, 9)} == {(3, "POSTED", AGAIN)}


# ---------------------------------------------------------------- 3. foreign amounts (R-275)
# 15.36, the open invoices and bills
def test_open_invoices_and_bills_in_a_foreign_currency_are_valued_and_taken_back(yre):
    w = books(yre, "YEC", usd=True)
    c = customer(w, "Nevada Works Inc.", currency="USD", taxes=["GST_ZERO"])
    a = leave(w, invoice(w, c, row("Work", "1000.00"), date="2026-06-10"))
    owed(w, add(w, "SUPPLIER", "Reno Paper Inc.", currency="USD"), "500.00", "2026-06-10", currency="USD")
    assert (balance(w, "Customers owe us"), balance(w, "We owe suppliers")) == (136000, -68000)
    at(w["inst"], AFTER)
    next_year(w)
    r = plan(w)
    assert r["stops"] == [] and [(q["what"], q["label"], q["amount_minor"], q["says"], [(z["account"]["name"], z.get("debit_minor", 0), z.get("credit_minor", 0)) for z in q["lines"]]) for q in r["rows"]] == [
        ("RECEIVABLE", "USD", 2000, "Open invoices at the year-end: USD 1,000.00 at 1.38", [("Customers owe us", 2000, 0), ("Exchange differences", 0, 2000)]),
        ("PAYABLE", "USD", 1000, "Open bills at the year-end: USD 500.00 at 1.38", [("Exchange differences", 1000, 0), ("We owe suppliers", 0, 1000)])]
    x = press(w)
    assert x["outcome"] == "BOOKED" and {q["back"]["state"] for q in x["year_end"]["rows"]} == {"BOOKED"}
    assert [[moved(w, n, y) for y in (2026, 2027)] for n in ("Customers owe us", "We owe suppliers", "Exchange differences")] == [[138000, -2000], [-69000, 1000], [-1000, 1000]]
    # paid in January at 1.40: the invoice leaves the books at the rate of its own day, and the whole difference is shared between the two years
    settle(w, "PAYMENT", {"customer": c["id"], "day": "2027-01-15", "account": money(w, "US account"), "amount": "1000.00", "shares": given((a, "1000.00"))})
    assert ([moved(w, n, 2027) for n in ("US account", "Exchange differences")], balance(w, "Customers owe us")) == ([140000, -3000], 0)
    assert {q["state"] for q in plan(w)["rows"]} == {"SAME"} and press(w)["outcome"] == "UNCHANGED"  # what is paid after the year-end changes nothing in it


def test_the_press_waits_for_a_missing_rate_and_for_the_opening_of_a_foreign_account(yre):
    w = books(yre, "YED", usd=True)
    web(w, "fx_rate_set", currency="EUR", day="2026-07-10", rate="1.6", reason="Rate agreed with the customer", source="Contract of July")
    leave(w, invoice(w, customer(w, "Lyon Works SA", currency="EUR", taxes=["GST_ZERO"]), row("Work", "100.00"), date="2026-07-10"))
    confirm(w, csv_import(w["bk"], w["usd"], "2026-06-01", "2026-06-30", [("2026-06-10", "CONSULTING FEE", "100.00")], "250.00", "350.00")[1])
    at(w["inst"], AFTER)
    r = plan(w)
    assert [(s["code"], s.get("currency"), s.get("day"), s.get("name")) for s in r["stops"]] == [("RATE", "EUR", CUT, None), ("OPENING", None, None, "US account")] and r["rows"] == []
    x = press(w)
    assert (no(x), x["items"]) == (("E-YEAR-END", "STOPS"), ["OPENING", "RATE"])
    web(w, "fx_rate_set", currency="EUR", day=CUT, rate="1.62", reason="Rate agreed with the customer", source="Contract of July")
    r = plan(w)
    assert ([s["code"] for s in r["stops"]], [(q["what"], q["amount_minor"], q["basis"]["rate"]) for q in r["rows"]]) == (["OPENING"], [("RECEIVABLE", 200, "1.62")])
    assert press(w)["items"] == ["OPENING"]
    # the opening balance says what the account held: 250.00 at 1.35 and 100.00 at 1.36 are 473.50, and 350.00 at 1.38 are 483.00
    post(w, kind="OPENING", date="2026-01-01", description="Opening balances", lines=[dr(money(w, "US account"), "337.50", foreign_minor=25000, currency="USD", rate="1.35", rate_source="BANK_OF_CANADA"), cr(acc(w, "Retained earnings"), "337.50")])
    r = plan(w)
    assert (r["stops"], {q["what"]: q["amount_minor"] for q in r["rows"]}) == ([], {"RECEIVABLE": 200, "BANK": 950})
    assert press(w)["outcome"] == "BOOKED" and balance(w, "US account") == 48300


# ---------------------------------------------------------------- 4. when the press is refused
def test_a_running_a_foreign_a_reviewed_and_a_closed_year(yre):
    w = books(yre, "YEE")
    put(w, "DEFERRAL", type="PREPAID", party="Quay Rentals", amount="600.00", account="Rent", **days("2026-07-01", "2027-06-30"))
    assert plan(w) == {"state": "RUNNING", "until": CUT}
    x = press(w, seen="0" * 64)
    assert (no(x), x["until"]) == (("E-YEAR-END", "RUNNING"), CUT) and waits(w) == 0
    assert "year_end" not in web(w, "book_check", fiscal_year=2025) and "rest" not in web(w, "book_check", fiscal_year=2025)
    for action in ("YEAR_END", "UNDO", "REST"):
        assert no(call(w, "book_entries_do", action=action, fiscal_year=2025, seen="0" * 64, reason="The books of 2025")) == ("E-BOOK-SOURCE", "NOT_OWN_BOOKS")
    assert no(call(w, "book_entries_do", action="ALL", fiscal_year=2026)) == ("E-INPUT", "action")
    at(w["inst"], AFTER)
    assert press(w)["outcome"] == "BOOKED"
    # a year that was marked as reviewed takes another entry with a reason, and the mark is gone then
    put(w, "DEFERRAL", type="PREPAID", party="Harbour Parking", amount="200.00", account="Vehicle costs", **days("2026-12-01", "2027-01-31"))
    reviewed(w)
    assert check(w)["year"]["stage"] == "REVIEWED"
    assert faults(press(w)) == {"reason": "The year 2026 is marked as reviewed. Enter the reason for the change, at least 3 characters."}
    assert press(w, reason="The parking was missing")["outcome"] == "BOOKED" and review(w) == ("WITHDRAWN", "The parking was missing")
    assert (check(w)["year"]["stage"], balance(w, "Prepaid expenses")) == ("OPEN", 40000)
    # a closed year shows what was booked and takes nothing
    lock(w, "2026-01-01", CUT)
    r = plan(w)
    assert r["state"] == "CLOSED" and sorted((q["what"], q["amount_minor"], q["state"]) for q in r["rows"]) == [("PREPAID", 10000, "SAME"), ("PREPAID", 30000, "SAME")]
    for action in ("YEAR_END", "UNDO", "REST"):
        assert press(w, action, **({"seen": "0" * 64} if action == "YEAR_END" else {"reason": "After the close"}))["code"] == "E-YEAR-LOCKED"
    assert balance(w, "Prepaid expenses") == 40000


def test_no_ai_and_no_user_of_a_cpa_books_the_year_end(yre, tmp_path_factory):
    w = books(yre, "YEF")
    for action in ("YEAR_END", "UNDO", "REST"):
        assert w["inst"].call(w["bk"].owner, "book_entries_do", company_id=w["bk"].cid, action=action, fiscal_year=2026, seen="0" * 64, reason="Asked by the owner")["code"] == "E-USER-ACTION-REQUIRED"
    p = platform(tmp_path_factory, "yep")
    year = p["inst"].sql("SELECT id FROM tfai_fiscal_period WHERE company_id = %s AND end_date = %s", [p["K1"], CUT])[0][0]
    p["inst"].sql("SELECT tfai_book_source_set_do(%s, %s, %s, 'OWN', 'The books are kept here')", [p["K1"], me(p, "ada")["id"], year])
    ask = {"action": "REST", "fiscal_year": 2026}
    assert [by(p, n, "book_entries_do", k, **ask)["code"] for n, k in (("uma", "K1"), ("uma", "K2"))] == ["E-AUTH-ROLE"] * 2
    assert {k: by(p, "ada", "book_entries_do", "K1", **ask)[k] for k in ("outcome", "count")} == {"outcome": "UNCHANGED", "count": 0}
    assert by(p, "uma", "book_check", "K1", fiscal_year=2026)["rest"] == {"lines": 0, "pay_runs": 0}


# ---------------------------------------------------------------- 5. what was recorded before the books were kept here
def test_confirmed_lines_and_approved_pay_runs_are_booked_later_with_one_press(yre):
    at(yre["inst"], NOW)
    w = {"inst": yre["inst"], "bk": Books(yre["inst"], "YEG")}
    confirm(w, bank(w, "2026-06-01", "2026-06-30", [("2026-06-05", "CARD SALES WEEK 23", "1300.00"), ("2026-06-09", "STATIONERY", "-45.00")], "0.00"))
    staff(w, {})
    _, number = paid(w)
    assert (number, count(w, "tfai_entry"), "rest" in web(w, "book_check", fiscal_year=2026)) == (None, 0, False)
    own_year(w)
    assert check(w)["rest"] == {"lines": 2, "pay_runs": 1} and points(w)["PAY_RUNS_NOT_BOOKED"] == 1
    x = press(w, "REST")
    assert (x["outcome"], x["count"], check(w)["rest"], count(w, "tfai_entry")) == ("BOOKED", 3, {"lines": 0, "pay_runs": 0}, 3)
    assert balance(w, "To be clarified") == -125500 and balance(w, "Wages") > 0 and "PAY_RUNS_NOT_BOOKED" not in points(w)
    x = press(w, "REST")
    assert (x["outcome"], x["count"], count(w, "tfai_entry")) == ("UNCHANGED", 0, 3)


# ---------------------------------------------------------------- 6. the entries of the CPA stand in the books themselves (R-266)
def test_an_entry_of_the_cpa_is_an_entry_of_the_books(yre):
    w = books(yre, "YEH")
    NO_CHART.add(w["bk"].cid)  # the company keeps its books here: no outside chart of accounts is brought in
    at(w["inst"], AFTER)
    tell = lambda **p: web(w, "cpa_adjustment_record", action="ENTER", **{**fee, **p})
    bad = lambda *lines: call(w, "cpa_adjustment_record", action="ENTER", **{**fee, "reference": "AJE 9", "lines": [*lines, {"account": "Office", "credit": "10.00"}]})
    fee = {"kind": "BOOK", "entry_date": CUT, "reference": "AJE 1", "description": "Depreciation of the computers", "lines": [{"account": "Depreciation", "debit": "500.00"}, {"account": "Computers, depreciation to date", "credit": "500.00"}]}
    a = tell()
    assert (a["outcome"], a["state"], a["entry_no"], a["ledger"]["place"], a["ledger"]["basis"], "correction" in a) == ("RECORDED", "IDENTIFIED", 1, "IN_BOOKS", "OWN_BOOKS", False)
    assert (facts(w, 1)[:4], last(w, 1)[2], {k: rec(w, 1)["owner"][k] for k in ("what", "kind")}) == (
        (CUT, "JOURNAL", "PROGRAM", "Entry of the CPA AJE 1: Depreciation of the computers"), [("Depreciation", 50000, 0, None), ("Computers, depreciation to date", 0, 50000, None)], {"what": "ACT", "kind": "CPA"})
    assert (tell()["outcome"], count(w, "tfai_entry"), count(w, "tfai_ledger_change_request")) == ("UNCHANGED", 1, 0)
    # the trial balance keeps it apart as an adjustment of the CPA
    assert w["inst"].sql("SELECT b.adjusted, b.closing FROM tfai_book_balance(%s, (SELECT f.id FROM tfai_fiscal_period f WHERE f.company_id = %s AND f.end_date = %s)) b WHERE b.account = 'Depreciation'", [w["bk"].cid, w["bk"].cid, CUT]) == [(50000, 50000)]
    # an account that is not there yet comes with its group and its code; everything else is refused with its reason
    b = tell(reference="AJE 2", description="Tools", lines=[{"account": "Depreciation of tools", "group": "EXPENSE", "gifi_code": "8670", "debit": "80.00"}, {"account": "Machinery, depreciation to date", "credit": "80.00"}])
    assert (last(w, b["entry_no"])[2][0], one(w, "Depreciation of tools")["code"]) == (("Depreciation of tools", 8000, 0, None), "8670")
    assert turn(w, "ARCHIVE", one(w, "Commission"), reason="Not used").get("ok") is not False
    for line, want in (({"account": "Shop tools"}, ("E-INPUT-MISSING", "gifi_code", None)), ({"account": "Shop tools", "group": "EXPENSE", "gifi_code": "1740"}, ("E-INPUT", "gifi_code", "GROUP")), ({"account": "Shop tools", "gifi_code": "1740"}, ("E-INPUT", "group", None)),
                       ({"account": "Customers owe us"}, ("E-INPUT", "account", "KEPT")), ({"account": "Commission"}, ("E-ACCOUNT-ARCHIVED", "account", None))):
        x = bad({**line, "debit": "10.00"})
        assert ((x["code"], x["field"], x.get("rule")), x["row"]) == (want, 1), x
    assert (count(w, "tfai_entry"), count(w, "tfai_cpa_adjustment")) == (2, 2)
    # an AI only proposes one; the confirmation of a person books it
    x = w["inst"].call(w["bk"].owner, "cpa_adjustment_record", company_id=w["bk"].cid, action="ENTER", **{**fee, "reference": "AJE 3"})
    assert (x["outcome"], count(w, "tfai_entry")) == ("AWAITING_USER_CONFIRMATION", 2)
    web(w, "decision_confirm", decision_id=x["decision_id"], decision_sha256=x["decision_sha256"])
    assert (count(w, "tfai_entry"), balance(w, "Depreciation")) == (3, 100000)
    # one that was read from a paper of the CPA
    _, paper = pdf_reading(w["bk"], [("aje_1.date", CUT), ("aje_1.description", "Prepaid supplies"), ("aje_1.line.1.account_code", "Prepaid expenses"), ("aje_1.line.1.debit", "50.00"), ("aje_1.line.2.account_code", "Office"), ("aje_1.line.2.credit", "50.00")], kind="OTHER", label="cpa-entry")
    c = record(w, paper, locator="aje_1", kind="BOOK")
    assert (c["outcome"], facts(w, c["entry_no"])[3], last(w, c["entry_no"])[2]) == ("RECORDED", "Entry of the CPA aje_1: Prepaid supplies", [("Prepaid expenses", 5000, 0, None), ("Office", 0, 5000, None)])
    # the page of the CPA papers: the accounts of the own books without the two that follow from invoices and bills
    r = web(w, "paper_list", fiscal_year=2026)
    names = {x["account"] for x in r["chart"]}
    assert r["own"] is True and all(x["id"] for x in r["chart"]) and {"Depreciation", "Depreciation of tools", "Chequing"} <= names and not names & {"Customers owe us", "We owe suppliers", "Commission"}
    assert [(e["reference"] if "reference" in e else e["locator"], e["ledger"]["place"], e["entry_no"]) for e in sorted(r["entries"], key=lambda e: e["entry_no"])] == [("AJE 1", "IN_BOOKS", 1), ("AJE 2", "IN_BOOKS", 2), ("AJE 3", "IN_BOOKS", 3), ("aje_1", "IN_BOOKS", 4)]
    # withdrawn with a reason: the entry is taken out with it
    x = web(w, "cpa_adjustment_record", action="WITHDRAW", adjustment_id=a["adjustment_id"], reason="Booked twice", evidence="Letter of the CPA")
    assert (x["outcome"], last(w, 1)[:2], facts(w, 1)[4], balance(w, "Depreciation")) == ("WITHDRAWN", (2, "VOID"), "CPA adjustment withdrawn: Booked twice", 50000)
    # a closed year takes no entry of the CPA
    lock(w, "2026-01-01", CUT)
    assert call(w, "cpa_adjustment_record", action="ENTER", **{**fee, "reference": "AJE 5"})["code"] == "E-YEAR-LOCKED"
