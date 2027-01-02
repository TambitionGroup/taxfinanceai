# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7: statement files of a bank in the formats OFX, QBO and QFX (banking 0068: bankfile_run.sql; R-268; criteria 15.29 and 15.30; field rule F-509):
what a file says, to which account it belongs, a line that comes twice, a balance that does not follow from its lines, the side of a card balance, the days that another
statement covers, and what a person can do with a file that did not fit. How the agent reads such a file is in tests/test_wp03_formats.py, the page in
worker/test/accounts.test.mjs. Every name, number and amount is made up; every expected value is worked out here by hand."""
import re
import uuid
from datetime import date, timedelta

import psycopg
import pytest

from .test_ledger_book import bank, lock
from .test_sale_papers import NOW, own_year
from .test_settle_papers import balance, company, confirm
from .test_trade_records import call, faults
from .test_wp02_intake import at
from .test_wp13_invoices import web
from .test_wp15_registers import made

WHY = "Enter the reason, at least 3 characters."


@pytest.fixture(scope="module")
def bfl(tmp_path_factory, bootstrapped):
    """A company whose books of 2026 are kept here, without any bank statement."""
    w = made(tmp_path_factory, "bfl", ledger=False, accept=False)
    w["inst"].as_delivered()
    at(w["inst"], NOW)
    own_year(w)
    return w


def day(text):
    return text.replace("-", "")


def ofx(lines, balance=None, start=None, end=None, number="000400-0012344321", card=False, currency="CAD", asof=None):
    """A file as a bank writes it. lines: (day, amount, words, number of the bank or None)."""
    rows = "".join(f"<STMTTRN>\n<TRNTYPE>{'DEBIT' if a.startswith('-') else 'CREDIT'}\n<DTPOSTED>{day(d)}120000[-5:EST]\n<TRNAMT>{a}\n" + (f"<FITID>{k}\n" if k else "") + f"<NAME>{t}\n</STMTTRN>\n" for d, a, t, k in lines)
    who = f"<CCACCTFROM>\n<ACCTID>{number}\n</CCACCTFROM>\n" if card else f"<BANKACCTFROM>\n<BANKID>000400\n<ACCTID>{number}\n<ACCTTYPE>CHECKING\n</BANKACCTFROM>\n"
    span = (f"<DTSTART>{day(start)}\n" if start else "") + (f"<DTEND>{day(end)}\n" if end else "")
    last = f"<LEDGERBAL>\n<BALAMT>{balance}\n<DTASOF>{day(asof or end or lines[-1][0])}\n</LEDGERBAL>\n" if balance is not None else ""
    s, m = ("CCSTMTRS", "CREDITCARDMSGSRSV1") if card else ("STMTRS", "BANKMSGSRSV1")
    return (f"OFXHEADER:100\nDATA:OFXSGML\nVERSION:102\nNEWFILEUID:{uuid.uuid4().hex}\n\n<OFX>\n<SIGNONMSGSRSV1>\n<SONRS>\n<FI>\n<ORG>Synthetic Bank\n</FI>\n</SONRS>\n</SIGNONMSGSRSV1>\n<{m}>\n<{s}>\n<CURDEF>{currency}\n{who}"
            f"<BANKTRANLIST>\n{span}{rows}</BANKTRANLIST>\n{last}</{s}>\n</{m}>\n</OFX>\n")


def arrives(w, text, name="june.ofx"):
    """The file lies in the Inbox and its text was read; the answer is what the program made of it."""
    inst, bk = w["inst"], w["bk"]
    src = inst.register(bk.usr, bk.cid, text.encode(), name)
    with psycopg.connect(inst.super_url()) as c:  # the verifier of these tests knows no OFX; the one of the agent does (tests/test_wp03_formats.py)
        c.execute("SET LOCAL session_replication_role = replica")
        c.execute("UPDATE tfai_source_record SET media_type = 'application/x-ofx' WHERE id = %s", [src])
    inst.sql("SELECT tfai_bank_file_take(%s, %s, %s)", [bk.cid, src, text])
    return file(w, src)


def file(w, src):
    return next(f for f in web(w, "line_confirm_list", fiscal_year=2026)["files"] if f["source_id"] == src)


def step(w, f, action, **p):
    """What a person presses beside a file; the raw answer."""
    return call(w, "bank_files_do", source_id=f["source_id"], version_no=f["version_no"], action=action, **p)


def held(w, account=None):
    """The lines that stand on an account: how many, and how many statements."""
    return w["inst"].sql("SELECT (SELECT count(*) FROM tfai_txn_line WHERE account_id = %s), (SELECT count(*) FROM tfai_statement WHERE account_id = %s)", [account or w["bk"].acct] * 2)[0]


def says(f, *names):
    return {n: f["figures"][n] for n in names}


def read(w, text):
    return w["inst"].sql("SELECT tfai_ofx_read(%s)", [text])[0][0]


# ---------------------------------------------------------------- 1. a line that comes twice (R-268)
# 15.29
def test_the_lines_of_two_files_that_overlap_are_there_once(bfl):
    w = company(bfl, "BFA")
    first = date(2026, 6, 1)
    # line k stands on the k-th day; an odd one brings k dollars, an even one takes them
    rows = [((first + timedelta(days=k - 1)).isoformat(), f"{k}.00" if k % 2 else f"-{k}.00", f"Synthetic line {k}", f"N{k:04d}") for k in range(1, 36)]
    # 1 + 3 + … + 19 = 100 and 2 + 4 + … + 20 = 110: ten dollars less than the 1,000.00 before
    a = arrives(w, ofx(rows[:20], "990.00", "2026-06-01", "2026-06-20"))
    assert (a["state"], a["account_id"], a["from"], a["to"], a["count"]) == ("TAKEN", w["bk"].acct, "2026-06-01", "2026-06-20", 20)
    assert says(a, "new", "repeated", "opening", "opening_from", "sum", "closing") == {"new": 20, "repeated": 0, "opening": 100000, "opening_from": "FILE", "sum": -1000, "closing": 99000}
    # lines 16 to 35: five are here already. 21 + … + 35 = 224 and 22 + … + 34 = 196: 28 dollars more
    b = arrives(w, ofx(rows[15:], "1018.00", "2026-06-16", "2026-07-05"), "july.qbo")
    assert (b["state"], b["from"], b["to"]) == ("TAKEN", "2026-06-21", "2026-07-05")
    assert says(b, "new", "repeated", "opening", "opening_from", "sum", "closing") == {"new": 15, "repeated": 5, "opening": 99000, "opening_from": "STATEMENT", "sum": 2800, "closing": 101800}
    assert held(w) == (35, 2)
    # the same file once more: nothing is added, and nobody is asked
    again = arrives(w, ofx(rows[15:], "1018.00", "2026-06-16", "2026-07-05"), "july again.qfx")
    assert (again["state"], again["figures"]["new"], again["figures"]["repeated"], held(w)) == ("REPEATED", 0, 20, (35, 2))
    assert w["inst"].sql("SELECT code FROM tfai_exception WHERE company_id = %s AND status = 'OPEN' AND code IN ('CONTINUITY_GAP', 'STATEMENT_OVERLAP', 'BALANCE_MISMATCH')", [w["bk"].cid]) == []
    # the lines wait for the confirmation of a person like those of every statement
    assert balance(w, "Chequing") == 0
    for f in (a, b):
        confirm(w, f)
    assert balance(w, "Chequing") == 1800 and w["inst"].sql("SELECT count(*) FROM tfai_entry WHERE company_id = %s", [w["bk"].cid]) == [(35,)]


def test_a_bank_that_gives_no_numbers_or_other_ones_brings_no_line_twice(bfl):
    w = company(bfl, "BFB")
    # two lines of one day that look the same are two lines, not one
    same = [("2026-06-02", "-4.50", "Coffee", None), ("2026-06-02", "-4.50", "Coffee", None), ("2026-06-03", "20.00", "Deposit", None)]
    a = arrives(w, ofx(same, "111.00", "2026-06-01", "2026-06-03"))
    assert (a["state"], says(a, "new", "opening", "sum")) == ("TAKEN", {"new": 3, "opening": 10000, "sum": 1100})
    b = arrives(w, ofx([*same, ("2026-06-05", "-11.00", "Coffee", None)], "100.00", "2026-06-01", "2026-06-05"))
    assert (b["state"], says(b, "new", "repeated"), held(w)) == ("TAKEN", {"new": 1, "repeated": 3}, (4, 2))
    # a bank that numbers its lines anew in every file: on a day that is covered, day and amount decide
    c = arrives(w, ofx([("2026-06-03", "20.00", "Deposit", "X1"), ("2026-06-05", "-11.00", "Coffee", "X2"), ("2026-06-08", "5.00", "Interest", "X3")], "105.00", "2026-06-03", "2026-06-08"))
    assert (c["state"], says(c, "new", "repeated"), held(w)) == ("TAKEN", {"new": 1, "repeated": 2}, (5, 3))
    # and the statement of the bank as a table before the file is known in the same way
    bank(w, "2026-06-09", "2026-06-15", [("2026-06-10", "Rent of the shop", "-60.00")], "105.00")
    d = arrives(w, ofx([("2026-06-10", "-60.00", "RENT", "X7"), ("2026-06-17", "-1.00", "Fee", "X8")], "44.00", "2026-06-09", "2026-06-17"))
    assert (d["state"], says(d, "new", "repeated"), d["from"], held(w)) == ("TAKEN", {"new": 1, "repeated": 1}, "2026-06-16", (7, 5))


# ---------------------------------------------------------------- 2. a file that does not fit stops, and none of its lines is stored (R-268)
# 15.30
def test_a_balance_that_does_not_follow_from_the_lines_stops_the_file(bfl):
    w = company(bfl, "BFC")
    bank(w, "2026-06-01", "2026-06-30", [("2026-06-12", "Sale", "1000.00")], "0.00")
    rows = [("2026-07-02", "-100.00", "Rent", "R1"), ("2026-07-03", "50.00", "Refund", "R2")]
    f = arrives(w, ofx(rows, "960.00", "2026-07-01", "2026-07-05"))
    assert (f["state"], f["reason"], held(w)) == ("STOPPED", "BALANCE", (1, 1))
    assert says(f, "opening", "opening_from", "sum", "computed", "closing", "difference") == {"opening": 100000, "opening_from": "STATEMENT", "sum": -5000, "computed": 95000, "closing": 96000, "difference": 1000}
    waits = lambda: w["inst"].sql("SELECT tfai_home_waits(%s) ->> 'bank_files'", [w["bk"].cid])[0][0]
    assert waits() == "1"
    # it is not repaired by asking again, only by the file that is right; until then a person can set it aside and says why
    r = step(w, f, "AGAIN")
    assert (r["ok"], r["outcome"], r["file"]["version_no"], r["file"]["reason"]) == (True, "STOPPED", 2, "BALANCE")
    assert step(w, f, "AGAIN")["code"] == "E-STATE-TRANSITION"  # an old page
    f = r["file"]
    assert faults(step(w, f, "ASIDE")) == faults(step(w, f, "ASIDE", reason="x")) == {"reason": WHY}
    f = step(w, f, "ASIDE", reason="The bank wrote the file wrongly")["file"]
    assert (f["state"], f["note"], waits(), held(w)) == ("SET_ASIDE", "The bank wrote the file wrongly", "0", (1, 1))
    good = arrives(w, ofx(rows, "950.00", "2026-07-01", "2026-07-05"))
    assert (good["state"], held(w)) == ("TAKEN", (3, 2)) and step(w, good, "ASIDE", reason="Too late")["code"] == "E-STATE-TRANSITION"
    # the wrong file is read again: its lines are here by now, so it adds nothing
    assert (step(w, f, "AGAIN")["outcome"], held(w)) == ("REPEATED", (3, 2))


def test_the_first_file_goes_on_from_the_opening_balance_of_the_settings(bfl):
    w = company(bfl, "BFD")
    # the settings say 0.00 on 2026-01-01; 100.00 came in, so the file cannot close with 120.00
    f = arrives(w, ofx([("2026-01-05", "100.00", "Capital", "S1")], "120.00", "2026-01-01", "2026-01-31"))
    assert (f["state"], f["reason"], says(f, "opening", "opening_from", "difference")) == ("STOPPED", "BALANCE", {"opening": 0, "opening_from": "SETTINGS", "difference": 2000})
    assert (arrives(w, ofx([("2026-01-05", "100.00", "Capital", "S1")], "100.00", "2026-01-01", "2026-01-31"))["state"], held(w)) == ("TAKEN", (1, 1))


# 15.30
def test_a_file_in_us_dollars_never_reaches_an_account_in_canadian_dollars(bfl):
    w = company(bfl, "BFE", usd=True)
    f = arrives(w, ofx([("2026-06-04", "75.00", "Royalty", "U1")], "575.00", "2026-06-01", "2026-06-30", currency="USD"))
    assert (f["state"], f["reason"], says(f, "currency", "account_currency"), held(w)) == ("STOPPED", "CURRENCY", {"currency": "USD", "account_currency": "CAD"}, (0, 0))
    assert [(a["name"], a["currency"]) for a in f["accounts"]] == [("US account", "USD")]
    assert faults(step(w, f, "ACCOUNT", account_id=w["bk"].acct)) == {"account": "The file is in USD, the account in CAD."}
    assert faults(step(w, f, "ACCOUNT")) == {"account": "Choose an account of the list."}
    r = step(w, f, "ACCOUNT", account_id=w["usd"])
    assert (r["outcome"], says(r["file"], "opening", "closing"), held(w), held(w, w["usd"])) == ("TAKEN", {"opening": 50000, "closing": 57500}, (0, 0), (1, 1))


def test_an_unknown_account_is_named_by_a_person_once(bfl):
    w = company(bfl, "BFF")
    f = arrives(w, ofx([("2026-06-04", "-9.00", "Fee", "A1")], "91.00", "2026-06-01", "2026-06-10", number="77-9999"))
    assert (f["state"], f["reason"], f["last4"], held(w)) == ("WAITING", "ACCOUNT_NONE", "9999", (0, 0))
    assert [a["name"] for a in f["accounts"]] == ["Chequing"]
    assert faults(step(w, f, "ACCOUNT", account_id=w["card"])) == {"account": "The file is of a bank account. Choose a bank account."}
    assert step(w, f, "ACCOUNT", account_id=w["bk"].acct)["outcome"] == "TAKEN"
    # the next file of the same account needs no answer; a file of another account of the same bank does
    g = arrives(w, ofx([("2026-06-14", "-1.00", "Fee", "A2")], "90.00", "2026-06-11", "2026-06-20", number="77-9999"))
    h = arrives(w, ofx([("2026-06-14", "-1.00", "Fee", "A2")], "90.00", "2026-06-11", "2026-06-20", number="77-8888"))
    assert (g["state"], g["account_id"], h["state"], h["reason"], held(w)) == ("TAKEN", w["bk"].acct, "WAITING", "ACCOUNT_NONE", (2, 2))


# ---------------------------------------------------------------- 3. the balance of a card (R-268)
def test_a_person_says_on_which_side_a_card_balance_stands_and_the_next_file_follows(bfl):
    w = company(bfl, "BFG")
    buys = [("2026-06-04", "-40.00", "Bookshop", "C1"), ("2026-06-20", "25.00", "Payment", "C2")]
    f = arrives(w, ofx(buys, "115.00", "2026-06-01", "2026-06-30", number="5555-5511", card=True))
    assert (f["state"], f["reason"], f["kind"], says(f, "balance"), held(w, w["card"])) == ("WAITING", "CARD_BALANCE", "CARD", {"balance": 11500}, (0, 0))
    r = step(w, f, "OWED")
    # what is owed: 100.00 before, 40.00 more, 25.00 less
    assert (r["outcome"], says(r["file"], "opening", "sum", "closing")) == ("TAKEN", {"opening": 10000, "sum": 1500, "closing": 11500})
    assert w["inst"].sql("SELECT description, effect, amount_minor FROM tfai_txn_line WHERE account_id = %s ORDER BY line_no", [w["card"]]) == [("Bookshop", "INCREASE", 4000), ("Payment", "DECREASE", 2500)]
    # the balance before is known now, so nobody is asked; a bank that writes what is owed with a minus is understood as well
    g = arrives(w, ofx([("2026-07-02", "-10.00", "Bookshop", "C3")], "125.00", "2026-07-01", "2026-07-03", number="5555-5511", card=True))
    h = arrives(w, ofx([("2026-07-05", "-5.00", "Bookshop", "C4")], "-130.00", "2026-07-04", "2026-07-06", number="5555-5511", card=True))
    assert [(x["state"], x["figures"]["closing"]) for x in (g, h)] == [("TAKEN", 12500), ("TAKEN", 13000)]
    assert step(w, g, "CREDIT")["code"] == "E-STATE-TRANSITION"
    # a file of the card never goes to a bank account
    k = arrives(w, ofx([("2026-07-05", "-5.00", "Bookshop", "C9")], "-5.00", "2026-07-04", "2026-07-06", number="6666-0000", card=True))
    assert (k["reason"], [a["name"] for a in k["accounts"]]) == ("ACCOUNT_NONE", ["Corporate card"])
    assert faults(step(w, k, "ACCOUNT", account_id=w["bk"].acct)) == {"account": "The file is of a credit card. Choose a credit card."}


def test_a_card_that_was_paid_too_much_stands_on_the_other_side(bfl):
    w = company(bfl, "BFH")
    f = arrives(w, ofx([("2026-06-20", "30.00", "Payment", "D1")], "12.00", "2026-06-01", "2026-06-30", number="5555-5511", card=True))
    r = step(w, f, "CREDIT")
    # 18.00 were owed, 30.00 were paid: the bank owes 12.00
    assert (r["outcome"], says(r["file"], "opening", "sum", "closing")) == ("TAKEN", {"opening": 1800, "sum": -3000, "closing": -1200})


# ---------------------------------------------------------------- 4. the days that another statement covers (R-268)
def test_a_file_fills_the_days_between_two_statements_and_changes_neither(bfl):
    w = company(bfl, "BFI")
    bank(w, "2026-06-01", "2026-06-10", [("2026-06-03", "Fee", "-10.00")], "100.00")
    bank(w, "2026-06-21", "2026-06-30", [("2026-06-25", "Rent", "-40.00")], "140.00")
    # a line on a day that the first statement covers, and that statement does not show it
    f = arrives(w, ofx([("2026-06-03", "-10.00", "Fee", "E1"), ("2026-06-05", "-7.00", "Parking", "E2")], "83.00", "2026-06-01", "2026-06-10"))
    assert (f["state"], f["reason"], f["figures"]["count"], f["figures"]["rows"]) == ("STOPPED", "INSIDE", 1, [{"day": "2026-06-05", "says": "Parking", "minor": -700}])
    # the days between: 90.00 and 45.00 do not reach the 140.00 with which the next statement begins
    f = arrives(w, ofx([("2026-06-15", "45.00", "Deposit", "E3")], "135.00", "2026-06-11", "2026-06-20"))
    assert (f["reason"], says(f, "next", "next_day", "closing", "difference")) == ("NEXT_BALANCE", {"next": 14000, "next_day": "2026-06-21", "closing": 13500, "difference": 500})
    assert held(w) == (2, 2)
    f = arrives(w, ofx([("2026-06-15", "50.00", "Deposit", "E4")], "140.00", "2026-06-11", "2026-06-20"))
    assert (f["state"], f["from"], f["to"], held(w)) == ("TAKEN", "2026-06-11", "2026-06-20", (3, 3))
    # new lines before and after what is here: two files are needed
    f = arrives(w, ofx([("2026-05-28", "-1.00", "Fee", "E5"), ("2026-07-02", "-1.00", "Fee", "E6")], "99.00", "2026-05-25", "2026-07-03"))
    assert (f["reason"], says(f, "between_from", "between_to")) == ("AROUND", {"between_from": "2026-06-01", "between_to": "2026-06-10"})
    # a late line of the last day of a statement: alone it has no place, with the days after it it has
    late = ("2026-06-30", "-5.00", "Late fee", "E7")
    f = arrives(w, ofx([late], "95.00", "2026-06-30", "2026-06-30"))
    assert (f["reason"], f["figures"]["day"], held(w)) == ("SAME_DAY", "2026-06-30", (3, 3))
    f = arrives(w, ofx([late, ("2026-07-02", "-1.00", "Fee", "E8")], "94.00", "2026-06-30", "2026-07-03"))
    assert (f["state"], f["from"], f["to"], says(f, "opening", "closing"), held(w)) == ("TAKEN", "2026-06-30", "2026-07-03", {"opening": 10000, "closing": 9400}, (5, 4))
    # days without a movement are covered too, so that no month is asked for in vain
    f = arrives(w, ofx([], "94.00", "2026-07-04", "2026-07-08"))
    assert (f["state"], f["figures"]["lines"], f["from"], f["to"], held(w)) == ("TAKEN", 0, "2026-07-04", "2026-07-08", (5, 5))


def test_a_file_that_leaves_days_open_is_taken_and_the_days_are_named(bfl):
    w = company(bfl, "BFM")
    bank(w, "2026-04-01", "2026-04-30", [("2026-04-03", "Fee", "-10.00")], "100.00")
    # May is missing: 90.00 at the end of April, 75.00 at the start of June
    f = arrives(w, ofx([("2026-06-15", "25.00", "Deposit", "M1")], "100.00", "2026-06-01", "2026-06-20"))
    assert (f["state"], f["figures"]["opening_from"], held(w)) == ("TAKEN", "FILE", (2, 2))
    assert w["inst"].sql("SELECT code, evidence_refs ->> 'period_from', evidence_refs ->> 'period_to' FROM tfai_exception WHERE company_id = %s AND subject_id = %s AND status = 'OPEN' AND code = 'COVERAGE_GAP'", [w["bk"].cid, f["statement_id"]]) == [("COVERAGE_GAP", "2026-05-01", "2026-05-31")]


def test_a_closed_year_takes_no_line_of_a_file(bfl):
    w = company(bfl, "BFJ")
    lock(w, "2026-01-01", "2026-12-31")
    f = arrives(w, ofx([("2026-06-04", "-9.00", "Fee", "F1")], "91.00", "2026-06-01", "2026-06-10"))
    assert (f["state"], f["reason"], f["figures"]["day"], held(w)) == ("STOPPED", "YEAR_CLOSED", "2026-12-31", (0, 0))
    lock(w, "2026-01-01", "2026-12-31", "UNLOCK")
    assert step(w, f, "AGAIN")["outcome"] == "TAKEN"


# ---------------------------------------------------------------- 5. what a file can say (F-509)
def test_the_content_of_a_file_is_read_whole_or_not_at_all(bfl):
    one = [("2026-06-04", "-9.00", "Fee", "G1")]
    good = ofx(one, "91.00", "2026-06-01", "2026-06-10")
    for want, text in (({"stop": "FORMAT"}, "date,description,amount\n2026-06-04,Fee,-9.00\n"), ({"stop": "FORMAT"}, "<OFX></OFX>"), ({"stop": "INVESTMENT"}, "<OFX><INVSTMTRS></INVSTMTRS></OFX>"), ({"stop": "SEVERAL_ACCOUNTS", "number": 2}, good + good),
                       ({"stop": "NO_CURRENCY"}, good.replace("<CURDEF>CAD\n", "")), ({"stop": "NO_BALANCE"}, ofx(one, None, "2026-06-01", "2026-06-10")), ({"stop": "LINE", "line": 1}, good.replace("<TRNAMT>-9.00", "<TRNAMT>nine")),
                       ({"stop": "LINE", "line": 2}, ofx([*one, ("2026-13-04", "-9.00", "Fee", "G2")], "82.00")), ({"stop": "TOO_MANY", "number": 5001}, good.replace("<STMTTRN>", "<STMTTRN>" * 5001))):
        assert read(bfl, text) == want
    # as XML with closing marks, with the words of a file twice, with letters written as codes, and with a decimal comma
    x = "<?xml version='1.0'?><OFX><STMTRS><CURDEF>cad</CURDEF><BANKACCTFROM><ACCTID>12-34 4321</ACCTID></BANKACCTFROM><BANKTRANLIST><DTSTART>20260601</DTSTART><DTEND>20260610</DTEND>" \
        "<STMTTRN><DTPOSTED>20260604</DTPOSTED><TRNAMT>-1.234,50</TRNAMT><FITID>1</FITID><NAME>M&amp;M SHOP</NAME><MEMO>M&amp;M SHOP TORONTO</MEMO></STMTTRN><STMTTRN><DTPOSTED>20260605</DTPOSTED><TRNAMT>1,234.50</TRNAMT><FITID>2</FITID>" \
        "<NAME>Transfer</NAME><MEMO>from 046 454 286</MEMO><CHECKNUM>17</CHECKNUM></STMTTRN><STMTTRN><DTPOSTED>20260606</DTPOSTED><TRNAMT>7</TRNAMT><FITID>3</FITID><TRNTYPE>INT</TRNTYPE></STMTTRN></BANKTRANLIST><LEDGERBAL><BALAMT>,50</BALAMT><DTASOF>20260610</DTASOF></LEDGERBAL></STMTRS></OFX>"
    r = read(bfl, x)
    assert (r["kind"], r["currency"], r["last4"], r["from"], r["to"], r["balance"], r["count"]) == ("BANK", "CAD", "4321", "2026-06-01", "2026-06-10", "0.50", 3)
    assert [(z["d"], z["a"], z["t"], z.get("r")) for z in r["lines"]][::2] == [("2026-06-04", "-1234.50", "M&M SHOP TORONTO", ""), ("2026-06-06", "7", "Int", "")]
    # neither the number of the account nor a long number in the words is kept
    assert r["lines"][1]["r"] == "17" and "046 454 286" not in str(r) and re.search("[0-9]{6}", r["lines"][1]["t"]) is None and "1234" not in str({k: v for k, v in r.items() if k != "lines"})
    # a file of an older program with letters of Windows
    assert bfl["inst"].sql("SELECT tfai_ofx_decode(convert_to('Caf' || chr(233), 'WIN1252')), tfai_ofx_decode(convert_to('Caf' || chr(233), 'UTF8'))") == [("Café", "Café")]


def test_the_three_formats_are_taken_by_name_and_go_to_the_reader(bfl):
    assert bfl["inst"].sql("SELECT tfai_upload_type(n) FROM unnest(ARRAY['June.OFX', 'june.qbo', 'june.QFX', 'june.csv', 'june.pdf', 'june.qif']) n") == [("application/x-ofx",)] * 3 + [("text/csv",), ("application/pdf",), (None,)]
    assert bfl["inst"].sql("SELECT tfai_intake_media_ok('application/x-ofx'), tfai_format_action('application/x-ofx', 100)") == [(True, "PARSE")]


# ---------------------------------------------------------------- 6. who may do it
def test_only_a_person_with_the_right_settles_a_file(bfl):
    w, other = company(bfl, "BFK"), company(bfl, "BFL")
    f = arrives(w, ofx([("2026-06-04", "-9.00", "Fee", "K1")], "91.00", "2026-06-01", "2026-06-10", number="77-9999"))
    p = {"company_id": w["bk"].cid, "source_id": f["source_id"], "version_no": 1, "action": "ACCOUNT", "account_id": w["bk"].acct}
    assert w["inst"].call(w["bk"].owner, "bank_files_do", **p)["code"] == "E-USER-ACTION-REQUIRED"  # an AI
    assert w["inst"].web_call(other["bk"].owner, "bank_files_do", **p)["code"] == "E-NOT-FOUND"
    assert w["inst"].web_call(other["bk"].owner, "bank_files_do", **dict(p, company_id=other["bk"].cid))["code"] == "E-NOT-FOUND"  # the file of another company
    assert w["inst"].web_call(w["bk"].owner, "bank_files_do", **dict(p, action="DELETE"))["code"] == "E-INPUT"
    assert file(w, f["source_id"])["state"] == "WAITING" and held(w) == (0, 0)
