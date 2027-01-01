# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7: statements of investment accounts (banking 0068: invest_run.sql; R-274; OD-198; criterion 15.31): the cash lines are read, checked and confirmed
like bank lines; a purchase moves its amount to "Investments" and is no cost; a sale takes the average cost off, the rest is gain or loss; the register shows what is held
and what was sold; units that do not agree with the statement keep the year from being marked as reviewed. Every name, number and amount is made up; every expected value
is worked out here by hand."""
import json
import uuid
from decimal import Decimal

import pytest

from .b19_world import Books
from .test_bill_papers import acc
from .test_book_accounts import check, journal, points, row, sums
from .test_sale_papers import NOW, count, own_year
from .test_settle_papers import balance, company, confirm, last, line
from .test_statement_accept import read, reasons, take, verify
from .test_transactions import part, rec, use
from .test_wp02_intake import at
from .test_wp05_chain import new_account
from .test_wp05_supplier import reading
from .test_wp11_calendar import step as run
from .test_wp13_invoices import web
from .test_wp15_registers import codes, made, put, reg

CASH, HELD, GAIN, OPEN, YIELD = "Broker", "Investments", "Gains and losses on investments", "To be clarified", "Interest and investment income"
CORP = "Example Corp"
SECURITY = {"SECURITY_SHORT", "HOLDING_DIFFERS", "SECURITY_LEFT"}


@pytest.fixture(scope="module")
def inv(tmp_path_factory, bootstrapped):
    """The installation of these tests; every test has a company of its own whose books of 2026 are kept here and whose books of 2025 are kept in Wave."""
    w = made(tmp_path_factory, "inv", ledger=False, accept=False)
    w["inst"].as_delivered()
    at(w["inst"], NOW)
    own_year(w)
    return w


def broker(inv, name):
    w = company(inv, name)
    w["broker"] = extra(w, "8801", CASH)
    return w


def extra(w, last4, name, currency="CAD"):
    return new_account(w["bk"], last4, kind="OTHER_ASSET", currency=currency, institution="Summit Securities", name=name)


def paper(rows, holdings=(), start="2026-06-01", end="2026-06-30", opening="0.00"):
    """The values of a statement as an AI reads them. A row is (day, text, amount) or (day, text, amount, action, security, units), a holding is (name, units, cost, value)."""
    out = [("period_start", start), ("period_end", end), ("opening_balance", opening), ("closing_balance", f"{Decimal(opening) + sum(Decimal(r[2]) for r in rows):.2f}"), ("holdings", str(len(holdings)))]
    for n, r in enumerate(rows, 1):
        out += [(f"line.{n}.{k}", v) for k, v in zip(("date", "description", "amount", "action", "security", "units"), r, strict=False)]
    for n, h in enumerate(holdings, 1):
        out += [(f"holding.{n}.{k}", v) for k, v in zip(("name", "units", "cost", "value"), h, strict=True)]
    return out


def brought(w, rows, holdings=(), last4="8801", currency=None, **p):
    """A statement whose values a person confirmed, taken over; its lines are not confirmed yet."""
    _, record = reading(w["bk"], paper(rows, holdings, **p), kind="INVESTMENT_STATEMENT", last4=last4, currency=currency)
    r = w["inst"].ok(w["bk"].owner, "statement_import", company_id=w["bk"].cid, record_id=record)
    assert r["balance_state"] == "BALANCED", r
    return r


def settled(w, rows, holdings=(), **p):
    st = brought(w, rows, holdings, **p)
    confirm(w, st)
    return st


def stock(w):
    """The securities of the page Reconcile, by name and currency."""
    return {(s["name"], s["currency"]): s for s in check(w)["securities"]}


def one(w, name=CORP, currency="CAD"):
    s = stock(w)[name, currency]
    return s["state"], s["units"], s["cost_minor"], s.get("average"), s.get("stated")


def counted(w, year=2026):
    """What the register counted from the statements: what is held, and the sales by their day."""
    return {e["values"].get("sold", "held"): e["values"] for e in reg(w, year)["entries"] if e.get("counted")}


def booked(w, says):
    """The entry behind a bank line: its version, its state, and its lines without the tax code."""
    version, state, lines = last(w, rec(w, line(w, says))["no"])
    return version, state, [x[:3] for x in lines]


def by_hand(w, **values):
    return put(w, "INVESTMENT", **{"type": "SHARES", "institution": "Old Bank", "name": CORP, "currency": "CAD", **values})


def spent(w):
    """How many lines stand on accounts of costs."""
    return w["inst"].sql("SELECT count(*) FROM tfai_entry_line l JOIN tfai_chart_account a ON a.company_id = l.company_id AND a.id = l.account_id WHERE l.company_id = %s AND a.grp = 'EXPENSE'", [w["bk"].cid])[0][0]


# ---------------------------------------------------------------- 1. average cost and gain (R-274)
# 15.31
def test_two_purchases_and_a_sale_are_counted_on_the_average_cost(inv):
    w = broker(inv, "SCA")
    st = brought(w, [("2026-06-01", "Money from chequing", "5000.00"), ("2026-06-02", "Bought 100 at 10.00", "-1000.00", "BUY", CORP, "100"), ("2026-06-10", "Bought 100 at 12.00", "-1200.00", "BUY", "EXAMPLE CORP.", "100"),
                     ("2026-06-20", "Sold 100 at 15.00", "1500.00", "SELL", CORP, "100"), ("2026-06-28", "Dividend", "25.00")], [(CORP, "100", "1100.00", "1480.00")])
    # read and checked, but not confirmed: it counts nowhere
    assert (sums(row(w, CASH)), stock(w), counted(w), count(w, "tfai_entry")) == (("WAITS", 432500, 0, 0, 432500, 0), {}, {}, 0)
    confirm(w, st)
    # 5,000.00 - 1,000.00 - 1,200.00 + 1,500.00 + 25.00 = 4,325.00, as the statement says
    assert sums(row(w, CASH)) == ("OK", 432500, 432500, 0, 0, 0)
    # 2,200.00 for 200 units are 11.00 each; 1,500.00 - 1,100.00 = 400.00; the deposit and the dividend wait for their purpose
    assert (balance(w, HELD), balance(w, GAIN), balance(w, OPEN), spent(w)) == (110000, -40000, -502500, 0)
    assert booked(w, "Bought 100 at 12.00") == (2, "POSTED", [(CASH, 0, 120000), (HELD, 120000, 0)])
    assert booked(w, "Sold 100 at 15.00") == (2, "POSTED", [(CASH, 150000, 0), (HELD, 0, 110000), (GAIN, 0, 40000)])
    r = rec(w, line(w, "Sold 100 at 15.00"))
    assert (r["kind"], r["trade"], r["line"]) == ("TRANSFER", {"action": "SELL", "security": CORP, "units": "100"}, line(w, "Sold 100 at 15.00"))
    assert check(w)["securities"] == [{"name": CORP, "currency": "CAD", "units": "100", "cost_minor": 110000, "average": "11", "value_minor": 148000, "value_day": "2026-06-30", "stated": "100", "state": "OK"}]
    held, sold = counted(w)["held"], counted(w)["2026-06-20"]
    assert {k: held[k] for k in ("type", "institution", "holding", "name", "currency", "bought", "quantity", "cost", "value", "value_day", "account")} == {
        "type": "SHARES", "institution": "Summit Securities", "holding": CASH, "name": CORP, "currency": "CAD", "bought": "2026-06-02", "quantity": "100", "cost": 110000, "value": 148000, "value_day": "2026-06-30", "account": HELD}
    assert (sold["quantity"], sold["cost"], sold["proceeds"], len(counted(w))) == ("100", 110000, 150000, 2)
    assert codes(reg(w), "ACCOUNT_DIFFERS") == [] and not SECURITY & set(points(w))


def test_the_last_sale_takes_what_is_left_so_no_cent_stays(inv):
    w = broker(inv, "SCB")
    settled(w, [("2026-06-01", "Money from chequing", "100.00"), ("2026-06-02", "Bought 3", "-100.00", "BUY", CORP, "3"), ("2026-06-10", "Sold first", "40.00", "SELL", CORP, "1"),
                ("2026-06-11", "Sold second", "40.00", "SELL", CORP, "1"), ("2026-06-12", "Sold third", "40.00", "SELL", CORP, "1")])
    # 100.00 / 3 = 33.33; of the 66.67 left the half is 33.34 (rounded), then 33.33 are left
    assert [booked(w, f"Sold {n}")[2][1:] for n in ("first", "second", "third")] == [[(HELD, 0, 3333), (GAIN, 0, 667)], [(HELD, 0, 3334), (GAIN, 0, 666)], [(HELD, 0, 3333), (GAIN, 0, 667)]]
    assert (balance(w, HELD), balance(w, GAIN), stock(w), sorted(counted(w))) == (0, -2000, {}, ["2026-06-10", "2026-06-11", "2026-06-12"])


def test_a_loss_a_reinvested_distribution_a_deposit_with_interest_and_a_sale_printed_before_its_purchase(inv):
    w = broker(inv, "SCC")
    settled(w, [("2026-06-01", "Money from chequing", "20000.00"), ("2026-06-02", "Bought shares", "-500.00", "BUY", CORP, "10"), ("2026-06-03", "Sold shares", "420.00", "SELL", CORP, "10"),
                ("2026-06-04", "Bought certificate", "-10000.00", "BUY", "Harbour GIC 4%", "10000"), ("2026-06-10", "Certificate paid back", "10400.00", "SELL", "Harbour GIC 4%", "10000"),
                ("2026-06-12", "Sold same day", "120.00", "SELL", "Second Corp", "10"), ("2026-06-12", "Bought same day", "-100.00", "BUY", "Second Corp", "10"),
                ("2026-06-15", "Bought fund", "-155.00", "BUY", "Lakeside Index Fund", "10"), ("2026-06-30", "Distribution", "5.00"), ("2026-06-30", "Reinvested", "-5.00", "BUY", "Lakeside Index Fund", "0.3333")],
            [("Lakeside Index Fund", "10.3333", "160.00", "161.20")])
    assert booked(w, "Sold shares")[2] == [(CASH, 42000, 0), (HELD, 0, 50000), (GAIN, 8000, 0)]
    # a term deposit pays interest, it makes no gain
    assert booked(w, "Certificate paid back")[2] == [(CASH, 1040000, 0), (HELD, 0, 1000000), (YIELD, 0, 40000)]
    assert booked(w, "Sold same day")[2] == [(CASH, 12000, 0), (HELD, 0, 10000), (GAIN, 0, 2000)]
    # 160.00 / 10.3333 = 15.4839; what is left of the money after a fee of no unit stays with the statement
    assert one(w, "Lakeside Index Fund") == ("OK", "10.3333", 16000, "15.4839", "10.3333") and list(stock(w)) == [("Lakeside Index Fund", "CAD")]
    assert (balance(w, HELD), balance(w, GAIN), balance(w, YIELD)) == (16000, 6000, -40000)
    assert {e["values"]["name"]: e["values"]["type"] for e in reg(w)["entries"] if e.get("counted")} == {CORP: "SHARES", "Harbour GIC 4%": "GIC", "Second Corp": "SHARES", "Lakeside Index Fund": "FUND"}


# ---------------------------------------------------------------- 2. units that the statements do not explain
def test_more_sold_than_held_waits_until_a_person_enters_what_was_there_before(inv):
    w = broker(inv, "SCD")
    settled(w, [("2026-06-01", "Money from chequing", "1000.00"), ("2026-06-05", "Bought 50", "-500.00", "BUY", CORP, "50"), ("2026-06-20", "Sold 80", "960.00", "SELL", CORP, "80")], [(CORP, "20", "180.00", "240.00")])
    assert booked(w, "Sold 80") == (1, "POSTED", [(CASH, 96000, 0), (OPEN, 0, 96000)])
    s = stock(w)[CORP, "CAD"]
    assert (s["state"], s["short_day"], s["units"], s["stated"], list(counted(w))) == ("SHORT", "2026-06-20", "50", "20", ["held"])
    p = points(w)
    assert (p["SECURITY_SHORT"], p["LINES_CLARIFY"], "HOLDING_DIFFERS" in p) == (1, 1, False)  # one point each, however many lines wait
    # 50 units bought for 400.00 the year before: 900.00 for 100 are 9.00 each; 80 of them cost 720.00, and 960.00 - 720.00 = 240.00
    item = by_hand(w, name="EXAMPLE CORP", bought="2025-11-03", quantity="50", cost="400.00")
    assert booked(w, "Sold 80") == (2, "POSTED", [(CASH, 96000, 0), (HELD, 0, 72000), (GAIN, 0, 24000)])
    assert one(w) == ("OK", "20", 18000, "9", "20") and not SECURITY & set(points(w))
    assert [e["item_id"] for e in reg(w)["entries"] if e.get("absorbed")] == [item] and counted(w)["held"]["bought"] == "2025-11-03"
    # the 400.00 of the year before are not in the books yet, and the register says so
    assert [(x["amount"], x["other"]) for x in reg(w)["problems"] if x["code"] == "ACCOUNT_DIFFERS"] == [(18000, -22000)]
    journal(w, "2026-01-01", "400.00", acc(w, HELD), acc(w, "Contributed surplus"), "Shares held before")
    assert balance(w, HELD) == 18000 and codes(reg(w), "ACCOUNT_DIFFERS") == []


def test_what_a_person_booked_for_a_sale_stays_as_it_is(inv):
    w = broker(inv, "SCE")
    settled(w, [("2026-06-01", "Money from chequing", "100.00"), ("2026-06-05", "Bought 5", "-50.00", "BUY", CORP, "5"), ("2026-06-20", "Sold 8", "96.00", "SELL", CORP, "8")])
    n = use(w, "Sold 8", part(w, "Other income"), kind="IN")["no"]
    before = last(w, n)
    by_hand(w, bought="2025-11-03", quantity="3", cost="30.00")
    assert last(w, n) == before and before[2][1][:3] == ("Other income", 0, 9600) and (balance(w, GAIN), counted(w)["2026-06-20"]["cost"]) == (0, 8000)


def test_units_that_came_and_left_without_money_need_no_line_and_a_value_only_when_they_left(inv):
    w = broker(inv, "SCF")
    settled(w, [("2026-05-04", "Money from chequing", "1000.00"), ("2026-05-05", "Bought 100", "-1000.00", "BUY", CORP, "100")], [(CORP, "100", "1000.00", "1010.00")], start="2026-05-01", end="2026-05-31")
    settled(w, [("2026-06-10", "Split 2 for 1", "0.00", "IN", CORP, "100"), ("2026-06-12", "Dividend", "10.00")], [(CORP, "200", "1000.00", "1500.00")])
    # the same cost for twice the units
    assert one(w) == ("OK", "200", 100000, "5", "200") and count(w, "tfai_txn_line") == 3
    settled(w, [("2026-07-06", "Merged into another company", "0.00", "OUT", CORP, "200"), ("2026-07-07", "Interest", "1.00")], start="2026-07-01", end="2026-07-09", opening="10.00")
    assert one(w) == ("LEFT", "0", 100000, None, "0") and points(w)["SECURITY_LEFT"] == 1
    # what they were worth is entered in the register: 1,500.00 - 1,000.00; the units came with the purchase and the split, not with this entry
    by_hand(w, bought="2026-05-05", quantity="200", cost="1000.00", sold="2026-07-06", proceeds="1500.00")
    sold = counted(w)["2026-07-06"]
    assert (sold["cost"], sold["proceeds"], len(counted(w)), stock(w)) == (100000, 150000, 1, {}) and not SECURITY & set(points(w))
    # no bank line belongs to it, so the books need an entry by hand; until then the register names the difference
    assert [(x["name"], x["amount"], x["other"]) for x in reg(w)["problems"] if x["code"] == "ACCOUNT_DIFFERS"] == [(HELD, 0, 100000)]


def test_units_on_the_shared_day_of_two_statements_count_once(inv):
    w = broker(inv, "SCG")
    settled(w, [("2026-06-01", "Money from chequing", "1000.00"), ("2026-06-02", "Bought 100", "-1000.00", "BUY", CORP, "100"), ("2026-06-15", "Split 2 for 1", "0.00", "IN", CORP, "100")], [(CORP, "200", "1000.00", "1100.00")], end="2026-06-15")
    settled(w, [("2026-06-15", "Split 2 for 1", "0.00", "IN", CORP, "100"), ("2026-06-20", "Interest", "5.00")], [(CORP, "200", "1000.00", "1200.00")], start="2026-06-15")
    assert one(w) == ("OK", "200", 100000, "5", "200") and stock(w)[CORP, "CAD"]["value_minor"] == 120000


def test_a_statement_that_says_another_number_of_units_keeps_the_year_open(inv):
    w = broker(inv, "SCH")
    extra(w, "8804", "Second broker")
    settled(w, [("2026-06-01", "Money from chequing", "1000.00"), ("2026-06-02", "Bought at the first", "-1000.00", "BUY", CORP, "100")], [(CORP, "90", "900.00", "990.00")])
    assert one(w) == ("DIFFERS", "100", 100000, "10", "90") and points(w)["HOLDING_DIFFERS"] == 1
    # the same security in two accounts is one: 2,400.00 for 200 units, 12.00 each
    settled(w, [("2026-06-01", "Money for the second", "1400.00"), ("2026-06-05", "Bought at the second", "-1400.00", "BUY", CORP, "100"), ("2026-06-20", "Sold at the second", "700.00", "SELL", CORP, "50")], [(CORP, "50", "700.00", "550.00")], last4="8804")
    assert booked(w, "Sold at the second")[2] == [("Second broker", 70000, 0), (HELD, 0, 60000), (GAIN, 0, 10000)]
    assert one(w) == ("DIFFERS", "150", 180000, "12", "140") and counted(w)["held"]["holding"] == "Broker, Second broker"


def test_an_entry_by_hand_that_is_the_purchase_itself_is_not_counted_twice(inv):
    w = broker(inv, "SCI")
    first = by_hand(w, bought="2026-06-03", quantity="100", cost="1005.00")
    assert counted(w) == {}
    settled(w, [("2026-06-01", "Money from chequing", "1000.00"), ("2026-06-02", "Bought 100", "-1000.00", "BUY", CORP, "100")], [(CORP, "100", "1000.00", "1010.00")])
    # the line says what was paid; the entry stays to be read, marked as taken over
    assert one(w) == ("OK", "100", 100000, "10", "100")
    assert [(e["item_id"], e["values"]["cost"]) for e in reg(w)["entries"] if e.get("absorbed")] == [(first, 100500)] and len(reg(w)["entries"]) == 2
    # a second one like it has no line of its own: those units were there before
    second = by_hand(w, bought="2026-06-04", quantity="100", cost="900.00")
    assert one(w) == ("DIFFERS", "200", 190000, "9.5", "100")
    web(w, "register_set", entries=[{"item_id": second, "withdraw": True, "reason": "Entered twice"}])
    assert one(w) == ("OK", "100", 100000, "10", "100")


# ---------------------------------------------------------------- 3. other currencies
def test_a_foreign_account_counts_its_cost_in_both_currencies_and_waits_for_a_missing_rate(inv):
    w = company(inv, "SCJ")
    extra(w, "8802", "Broker in dollars", "USD")
    w["inst"].bank_rates(("USD", "2026-06-02", "1.3"), ("USD", "2026-06-20", "1.4"))
    settled(w, [("2026-06-02", "Money in dollars", "1500.00"), ("2026-06-02", "Bought in dollars", "-1000.00", "BUY", CORP, "100"), ("2026-06-20", "Sold in dollars", "600.00", "SELL", CORP, "50")], [(CORP, "50", "500.00", "650.00")], last4="8802", currency="USD")
    # 1,000.00 at 1.30 are 1,300.00; the half of it is 650.00; 600.00 at 1.40 are 840.00
    assert booked(w, "Bought in dollars")[2] == [("Broker in dollars", 0, 130000), (HELD, 130000, 0)]
    assert booked(w, "Sold in dollars")[2] == [("Broker in dollars", 84000, 0), (HELD, 0, 65000), (GAIN, 0, 19000)]
    s = stock(w)[CORP, "USD"]
    assert (s["state"], s["units"], s["cost_minor"], s["cost_cad_minor"], s["average"], s["value_minor"]) == ("OK", "50", 50000, 65000, "10", 65000)
    held, sold = counted(w)["held"], counted(w)["2026-06-20"]
    assert (held["cost"], held["cost_cad"], sold["cost"], sold["cost_cad"], sold["proceeds"], sold["proceeds_cad"]) == (50000, 65000, 50000, 65000, 60000, 84000)
    assert sums(row(w, "Broker in dollars")) == ("OK", 110000, 110000, 0, 0, 0) and codes(reg(w), "ACCOUNT_DIFFERS") == []
    # no rate for euros: the purchase is known, but no value in Canadian dollars is made up
    extra(w, "8803", "Broker in euros", "EUR")
    settled(w, [("2026-06-03", "Money in euros", "300.00"), ("2026-06-03", "Bought in euros", "-200.00", "BUY", "Euro Fund", "10")], [("Euro Fund", "10", "200.00", "210.00")], last4="8803", currency="EUR")
    s = stock(w)["Euro Fund", "EUR"]
    assert (s["units"], s["cost_minor"], "cost_cad_minor" in s, balance(w, HELD), row(w, "Broker in euros")["state"]) == ("10", 20000, False, 65000, "WAITS")
    w["inst"].bank_rates(("EUR", "2026-06-03", "1.5"))
    assert run(w["inst"], "TICK")["ok"]
    assert (stock(w)["Euro Fund", "EUR"]["cost_cad_minor"], balance(w, HELD), row(w, "Broker in euros")["state"]) == (30000, 95000, "OK")


# ---------------------------------------------------------------- 4. corrections
def test_a_corrected_purchase_leaves_the_books_and_the_later_sale_follows(inv):
    w = broker(inv, "SCK")
    st = settled(w, [("2026-06-01", "Money from chequing", "5000.00"), ("2026-06-02", "Bought 100", "-1000.00", "BUY", CORP, "100"), ("2026-06-20", "Sold 50", "700.00", "SELL", CORP, "50")])
    assert booked(w, "Sold 50")[2] == [(CASH, 70000, 0), (HELD, 0, 50000), (GAIN, 0, 20000)]
    r = web(w, "line_correct", statement_id=st["statement_id"], reason="Read wrongly", lines=[{"line_no": 1, "version_no": 1, "amount": "4900.00"}, {"line_no": 2, "version_no": 1, "amount": "900.00"}])
    assert (r["outcome"], r["balance_state"]) == ("RECORDED", "BALANCED")
    # until a person has confirmed the new amounts there is no purchase, so the sale does not fit
    assert booked(w, "Bought 100")[:2] == (3, "VOID") and booked(w, "Sold 50") == (3, "POSTED", [(CASH, 70000, 0), (OPEN, 0, 70000)]) and balance(w, HELD) == 0
    assert (points(w)["SECURITY_SHORT"], stock(w)[CORP, "CAD"]["state"]) == (1, "SHORT")
    confirm(w, st)
    # 9.00 each: 450.00, and 700.00 - 450.00 = 250.00
    assert booked(w, "Bought 100") == (5, "POSTED", [(CASH, 0, 90000), (HELD, 90000, 0)]) and booked(w, "Sold 50") == (4, "POSTED", [(CASH, 70000, 0), (HELD, 0, 45000), (GAIN, 0, 25000)])
    assert [(h["version_no"], h.get("reason")) for h in rec(w, line(w, "Bought 100"))["history"]] == [
        (5, "A purchase of securities."), (4, "The bank line was confirmed again."), (3, "The bank line was corrected."), (2, "A purchase of securities."), (1, None)]
    assert [(h["version_no"], h.get("reason")) for h in rec(w, line(w, "Sold 50"))["history"]] == [(4, "A sale of securities."), (3, "The units of this line no longer fit."), (2, "A sale of securities."), (1, None)]


def test_a_purchase_that_comes_in_late_changes_the_average_of_the_sale_after_it(inv):
    w = broker(inv, "SCL")
    extra(w, "8804", "Second broker")
    settled(w, [("2026-06-01", "Money from chequing", "1000.00"), ("2026-06-02", "Bought 100", "-1000.00", "BUY", CORP, "100"), ("2026-06-20", "Sold 100", "1500.00", "SELL", CORP, "100")])
    assert booked(w, "Sold 100")[2][1:] == [(HELD, 0, 100000), (GAIN, 0, 50000)]
    settled(w, [("2026-06-01", "Money for the second", "1200.00"), ("2026-06-10", "Bought 100 more", "-1200.00", "BUY", CORP, "100")], last4="8804")
    assert booked(w, "Sold 100") == (3, "POSTED", [(CASH, 150000, 0), (HELD, 0, 110000), (GAIN, 0, 40000)]) and balance(w, HELD) == 110000
    assert rec(w, line(w, "Sold 100"))["history"][0]["reason"] == "The average cost or the rate changed."


# ---------------------------------------------------------------- 5. what a reading may say
GOOD = paper([("2026-06-01", "Money in", "1000.00"), ("2026-06-02", "Bought", "-1000.00", "BUY", CORP, "100"), ("2026-06-10", "Split", "0.00", "IN", CORP, "100")], [(CORP, "200", "1000.00", "1100.00")])


@pytest.mark.parametrize("change,check_name,keys", [
    ({}, None, None),
    ({"line.2.action": "buy"}, None, None),
    ({"line.2.units": "0.3333333333"}, None, None),
    ({"line.2.action": "HOLD"}, "SECURITIES", ["line.2.action"]),
    ({"line.2.action": None}, "SECURITIES", ["line.2.action"]),
    ({"line.2.security": None}, "SECURITIES", ["line.2.security"]),
    ({"line.2.units": "0"}, "SECURITIES", ["line.2.units"]),
    ({"line.2.units": "1,000"}, "FORMAT", ["line.2.units"]),
    ({"line.2.units": "-100"}, "FORMAT", ["line.2.units"]),
    ({"line.2.action": "SELL"}, "SECURITIES", ["line.2.amount"]),
    ({"line.2.action": "IN"}, "SECURITIES", ["line.2.amount"]),
    ({"line.3.action": "SELL"}, "SECURITIES", ["line.3.amount"]),
    ({"holdings": "2"}, "SECURITIES", ["holdings"]),
    ({"holdings": None}, "SECURITIES", ["holdings"]),
    ({"holding.1.name": None}, "SECURITIES", ["holding.1.name"]),
    ({"holding.1.units": None}, "SECURITIES", ["holding.1.units"]),
    ({"holding.1.cost": "1,000.00"}, "FORMAT", ["holding.1.cost"]),
])
def test_a_reading_whose_units_do_not_fit_is_stopped_with_the_values_named(inv, change, check_name, keys):
    values = [{"key": k, "value": change.get(k, v), "present": True} for k, v in GOOD if change.get(k, v) is not None]
    r = inv["inst"].sql("SELECT tfai_extract_validate('INVESTMENT_STATEMENT', 'CAD', %s::jsonb)", [json.dumps(values)])[0][0]
    if check_name is None:
        assert r["failed"] == [] and set(r["passed"]) == {"FORMAT", "REQUIRED", "TOTALS", "PERIOD", "SECURITIES"}
    else:
        assert r["failed"] == [{"check": check_name, "keys": keys}]


def test_a_statement_without_securities_and_a_bank_statement_are_checked_as_before(inv):
    plain = [{"key": k, "value": v, "present": True} for k, v in paper([("2026-06-01", "Interest", "10.00")]) if k != "holdings"]
    ask = lambda kind: inv["inst"].sql("SELECT tfai_extract_validate(%s, 'CAD', %s::jsonb)", [kind, json.dumps(plain)])[0][0]
    for kind in ("INVESTMENT_STATEMENT", "BANK_STATEMENT"):
        assert (ask(kind)["failed"], sorted(ask(kind)["passed"])) == ([], ["FORMAT", "PERIOD", "REQUIRED", "TOTALS"])


# ---------------------------------------------------------------- 6. from the file to the books
def filed(w, source, folder="2026/Investments"):
    """The source stands in this folder, as the Inbox run left it."""
    i, cid = w["inst"], w["bk"].cid
    rid = i.sql("INSERT INTO tfai_intake_request (id, company_id, scope, scope_hash, mode, entry_point, state, requested_by_id, requested_at, wake_attempts, run_count, files_seen, files_done, files_failed, closed_at) "
                "SELECT gen_random_uuid(), %s, 'INBOX', encode(sha256('INBOX'), 'hex'), 'INCREMENTAL', 'PROCESS_INBOX', 'DONE', (SELECT min(id) FROM auth_user), now(), 0, 1, 1, 1, 0, now() RETURNING id", [cid])[0][0]
    i.sql("INSERT INTO tfai_intake_item (company_id, request_id, file_id, revision, name, kind, step, state, outcome, source_id, attempts, updated_at, folder) VALUES (%s, %s, %s, '1', 'broker.pdf', 'FILE', 'REGISTERED', 'DONE', 'REGISTERED', %s, 1, now(), %s)",
          [cid, rid, "synthetic-" + uuid.uuid4().hex, source, folder])


def asked(w, source):
    """What the assistant is asked to do with this file."""
    return [x["what"] for s in web(w, "ai_steps", fiscal_year=2026)["steps"] for x in s["items"] if x["id"] == source]


def test_two_equal_readings_bring_the_statement_in_where_the_books_are_kept_here(inv):
    w = broker(inv, "SCM")
    bk = w["bk"]
    x = read(bk, GOOD, "8801", kind="INVESTMENT_STATEMENT")
    filed(w, x["sid"])
    assert asked(w, x["sid"]) == ["COMPARE"]
    assert reasons(verify(bk, x, GOOD)) == [] and asked(w, x["sid"]) == ["ENTER"]
    st = take(bk, x)
    assert st["ok"] is True and asked(w, x["sid"]) == []
    confirm(w, st)
    assert one(w) == ("OK", "200", 100000, "5", "200") and balance(w, HELD) == 100000
    # a reading whose units do not fit is not taken over
    bad = [(k, "150" if k == "holdings" else v) for k, v in GOOD]
    y = read(bk, bad, "8801", kind="INVESTMENT_STATEMENT")
    assert reasons(verify(bk, y, bad)) == ["CHECK_FAILED"] and take(bk, y)["code"] == "E-VALUE-UNCONFIRMED"


def test_a_company_with_its_books_in_wave_gets_the_register_and_no_entry(inv):
    n = {"inst": inv["inst"], "bk": Books(inv["inst"], "SCN")}
    extra(n, "8801", CASH)
    x = read(n["bk"], GOOD, "8801", kind="INVESTMENT_STATEMENT")
    filed(n, x["sid"])
    assert reasons(verify(n["bk"], x, GOOD)) == [] and asked(n, x["sid"]) == []  # the assistant is not asked to bring it in
    confirm(n, take(n["bk"], x))
    held = counted(n)["held"]
    assert (held["quantity"], held["cost"], "account" in held, count(n, "tfai_entry")) == ("200", 100000, False, 0)


def test_an_investment_statement_belongs_to_no_card_and_to_its_own_currency(inv):
    w = broker(inv, "SCO")
    extra(w, "8802", "Broker in dollars", "USD")
    for last4, currency, code in (("5511", None, "E-INPUT-KIND"), ("8802", None, "E-CURRENCY-MIX"), ("8801", "USD", "E-CURRENCY-MIX")):
        _, record = reading(w["bk"], GOOD, kind="INVESTMENT_STATEMENT", last4=last4, currency=currency)
        assert w["inst"].code(w["bk"].owner, "statement_import", company_id=w["bk"].cid, record_id=record) == code
    assert (count(w, "tfai_statement"), count(w, "tfai_security_trade")) == (0, 0)
