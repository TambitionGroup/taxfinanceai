# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7: its pages in a real browser (R-250, R-251, R-253, R-254, R-256, R-258, R-260 to R-264,
R-266 to R-273; criteria 15.19, 15.21, 15.22, 15.27, 15.28, 15.30, 15.36 to 15.41, 16.13, 16.19, 16.26, 16.33, 16.37, 16.43, 16.46, 17.1, 17.27 to 17.31 and 17.33; section 4 of the design). The runner of GitHub has the browser; the pages are
made by the views, the style sheet and the script of the Worker (worker/test/step7_browser.mjs), with invented values and without a server."""
from __future__ import annotations

import html
import json
import re
import shutil
import subprocess

import pytest

from tests.test_worker import WORKER


@pytest.fixture(scope="module")
def seen(tmp_path_factory):
    browser = next((b for b in ("google-chrome", "google-chrome-stable", "chromium") if shutil.which(b)), None)
    assert browser, "no browser on this machine"
    home = tmp_path_factory.mktemp("step7")
    all_of_it = {"windows": []}
    for n, part in enumerate(("1/4", "2/4", "3/4", "4/4", "live")):
        made = subprocess.run(["node", "--import", "./test/register.mjs", "test/step7_browser.mjs", part], cwd=WORKER, capture_output=True, text=True, timeout=120, check=False)
        assert made.returncode == 0, made.stderr[-3000:]
        page = home / f"page{n}.html"
        page.write_text(made.stdout, encoding="utf-8")
        shown = subprocess.run([browser, "--headless=new", "--no-sandbox", "--disable-gpu", f"--user-data-dir={home / 'profile'}", "--window-size=1600,1000", "--virtual-time-budget=60000", "--dump-dom",
                                page.as_uri()], capture_output=True, text=True, timeout=300, check=False)
        found = re.search(r'<pre id="result">(.*?)</pre>', shown.stdout, re.DOTALL)
        assert found and found.group(1), (part, shown.stderr[-3000:])
        one = json.loads(html.unescape(found.group(1)))
        all_of_it = {**all_of_it, **one, "windows": all_of_it["windows"] + one["windows"]}
    return all_of_it


def where(w):
    return w["name"], w["lang"], w["width"]


def test_no_page_goes_sideways_and_no_field_lies_over_another(seen):
    assert len(seen["windows"]) == 106 * 9 + 21
    assert [(where(w), w["sideways"], w["over"]) for w in seen["windows"] if w["sideways"] > 0] == []
    assert [(where(w), w["twice"]) for w in seen["windows"] if w["twice"]] == []
    assert [(where(w), w["small"]) for w in seen["windows"] if w["small"]] == []  # 16 pixels in every field of a form, so that a phone does not zoom into it


def test_the_list_stands_beside_the_record_on_a_wide_screen_and_makes_room_on_a_phone(seen):
    both = [w for w in seen["windows"] if w["beside"]]
    assert {w["name"] for w in both} == {"customer open", "customer new", "supplier open", "product open", "tax open", "invoice issued", "quote open", "plan active", "customer account", "payment open", "bill open", "transaction open", "bank line open", "account open"}
    for w in both:
        assert w["beside"]["list"] is (w["width"] >= 1100) and (w["width"] < 1100 or w["beside"]["left"]), where(w)


def test_the_paper_stands_beside_the_form_on_a_wide_screen_and_below_it_on_a_phone(seen):
    both = [w for w in seen["windows"] if w["paper"]]
    assert {w["name"] for w in both} == {"invoice new", "invoice draft", "plan draft", "payment new", "payment asked", "refund new", "write-off new",
                                         "payment made new", "bill empty", "bill by hand", "bill with lines", "bill of a computer", "bill twice", "transactions many",
                                         "transaction empty", "transaction in parts", "transfer new", "asset bought", "journal new", "transaction changed", "account new", "account below", "account changed"}
    for w in both:
        assert w["paper"] == {"beside": w["width"] >= 1100, "below": w["width"] < 1100}, where(w)


def test_the_button_save_stays_in_view_and_above_the_bar_of_a_phone(seen):
    forms = [w for w in seen["windows"] if w["save"]]
    assert len({w["name"] for w in forms}) == 34
    for w in forms:
        assert 0 <= w["save"]["top"] and w["save"]["bottom"] <= 900, (where(w), w["save"])
        if w["width"] < 700:
            assert w["save"]["bar"] is not None and w["save"]["bottom"] <= w["save"]["bar"] + 1, (where(w), w["save"])


# criterion 16.13: what is wrong is said beside the field when the person leaves it, and what was typed stays
def test_a_form_says_what_is_wrong_beside_the_field_and_keeps_what_was_typed(seen):
    s = seen.get("steps")
    assert s, seen.get("failed")
    email = "This is not an e-mail address. It has the form name@domain."
    assert s["while_typing"] == "" and s["after"] == [email, True] and s["corrected"] == ["", False]
    assert (s["postal"], s["postal_us"]) == ("The postal code has the form A1A 1A1.", "")
    assert s["no_name"] == [False, "Enter a name.", "name"]
    assert s["shut"] == [False, True, "contacts_2_phone"]  # a part that was shut opens at its field
    assert s["offline"] == [False, False, "Synthetic Birch"] and s["right"] == [True, True]
    assert re.search(r"[\u4e00-\u9fff]", s["chinese"]) and "This is not" not in s["chinese"]
    assert s["price"] == "The price has at most 4 decimals." and s["no_price"] == ["Enter a price. 0.00 is possible.", False] and s["price_right"] == ["", True]
    assert s["colour"] == "This colour is too light to read on white paper."


def test_a_large_logo_is_made_smaller_before_it_is_sent(seen):
    s = seen.get("steps")
    assert s, seen.get("failed")
    assert s["large"]["says"] == "" and s["large"]["width"] <= 1200 and s["large"]["height"] <= 600 and s["large"]["bytes"] <= 524288, s["large"]
    assert (s["small"]["bytes"], s["small"]["width"], s["small"]["height"]) == (s["small"]["before"], 300, 100), s["small"]
    assert s["no_picture"] == {"says": "Choose a picture as PNG or JPG."} and s["broken"] == {"says": "Choose a picture as PNG or JPG."}


# criteria 16.19 and 16.26: the figures are the ones of the server, and what stops the person stands beside its field
def test_an_invoice_is_counted_while_a_person_types_and_its_lines_are_worked_with(seen):
    s = seen.get("steps")
    assert s and "failed" not in seen, seen.get("failed")
    s = s["sale"]
    assert s["ready"] == [False, True] and s["tools"] is True
    assert s["typed"] == [True, False]  # "Issue" waits until the change is saved, and says so
    assert s["counted"] == [True, "19.89", "120.00", ["Subtotal", "170.00", "Discount", "-17.00", "HST 13 %", "19.89", "Total", "CAD 172.89"], "/app/sales/paper", "/app/sales/invoices/save", False]
    assert s["paper"] == [1, True, True, True]
    product, account = "33333333-3333-4333-8333-000000000011", "33333333-3333-4333-8333-000000000061"
    assert s["added"] == ["k1|k2|k3", {"product": product, "description": "Synthetic work\nby the hour", "quantity": "1", "unit": "hour", "price": "80.00", "taxes": "HST_ON|T1", "account": account}, "Synthetic hour", "k3.quantity", ""]
    assert s["abroad"] == ["", True, "The price of this product is in USD. Enter the price in CAD."]
    assert s["below"] == [False, "The price is not below 0. Use the discount.", "k4.price"]
    assert s["up"] == "k1|k2|k4|k3" and s["copied"] == ["k1|k2|k4|k3|k5", True, "k5.description"] and s["dropped"] == ["k1|k2|k3|k5", "k3.description"]
    assert s["buyer"] == ["HST_ON", "GST_ZERO", True]  # only a line without a tax and an account takes those of the customer
    assert s["saved"] is True


def test_a_paper_that_cannot_be_shown_takes_nothing_away(seen):
    s = seen.get("steps")
    assert s and "failed" not in seen, seen.get("failed")
    s = s["sale"]
    assert s["away"] == [True, "The paper cannot be shown at present. What you typed stays here.", "Synthetic other", 1]
    assert s["refused"] == [True, "The paper cannot be shown: a reset, archive or deletion request holds the company."] and s["back"] is True
    sums, says = s["chinese"]
    assert len(sums) == 4 and all(re.search(r"[\u4e00-\u9fff]", x) for x in (sums[0], sums[1], sums[3], says)), s["chinese"]
    assert s["days"] == [True, "2026-07-31, 2026-08-31, 2026-09-30"]
    assert s["end"] == [[False, False], [True, False], [False, True]]


# criteria 16.33 and 16.37: the database spreads the payment and asks for the difference; the person keeps the place and everything that was typed
def test_a_payment_is_spread_over_the_invoices_while_its_amount_is_typed(seen):
    s = seen.get("steps")
    assert s and "failed" not in seen, seen.get("failed")
    s = s["pay"]
    assert s["ready"] == [True, False, "400.00|200.00", 0]  # the button "Count anew" is only for a page without its script
    assert s["more"] == [True, True, "650.00", ["Amount received", "CAD 650.00"], False]
    assert s["asked"] == ["/app/payments/payment/check", "1", "650.00", "33333333-3333-4333-8333-000000000001", "c", 1]
    assert s["quiet"] == 1  # nothing is counted from a note
    assert s["over"] == [True, "CAD 15.00", "Synthetic other", "400.00|215.00", True]
    assert s["fee"] == [True, True, "CAD 15.00"]
    assert s["held"] == [True, "true"] and s["late"] == ["400.00|215.00", "Synthetic third", 1] and s["after"] == [True, 2]


def test_a_payment_form_without_an_answer_keeps_everything_and_says_what_is_wrong(seen):
    s = seen.get("steps")
    assert s and "failed" not in seen, seen.get("failed")
    s = s["pay"]
    assert s["stays"] == [[True, "1.00", "400.00|250.00", False]] * 2
    assert s["share"] == ["Enter an amount from 0.00 to 999,999,999.99.", False, True] and s["share_right"] == ["", False]
    assert s["nothing"] == [[False, "Enter an amount above 0.00.", "amount"]] * 2 and s["right"] == [True, ""]
    assert len(s["chinese"]) == 4 and all(re.search(r"[\u4e00-\u9fff]", x) for x in s["chinese"]), s["chinese"]


# criteria 16.43 and 16.46: the figures follow what is typed, the bill is divided into lines, and a thing that is used for years asks for its first day of use
def test_a_bill_by_hand_is_divided_into_lines_and_a_computer_asks_for_its_first_day_of_use(seen):
    s = seen.get("steps")
    assert s and "failed" not in seen, seen.get("failed")
    s = s["bill"]
    assert s["empty"] == [False, "Choose a supplier.", "supplier", ["line-k1"], 0]
    assert s["nothing"] == [False, "Enter the amount of the bill.", "amount"]
    assert s["filled"] == [True, True, "", "/app/bills/hand/check", True]  # the usual account of the supplier stands in the line
    assert s["two"] == [True, ["line-k1", "line-k2"], "k2.account", "1"]
    assert s["part"] == "Enter an amount, for example 120.00."
    assert s["parts"] == [True, "50.00", False, "Choose an account.", "k2.account"]  # the first line takes the rest
    assert s["computer"] == [True, "k2.account", "50", False, "Enter the first day of use.", "k2.in_service"]
    assert s["class"] == [False, "Enter the class as a number, for example 50 or 14.1.", "k2.class"] and s["right"] is True
    assert s["dropped"] == [True, ["line-k1"], True, "k2"]
    assert len(s["chinese"]) == 2 and all(re.search(r"[\u4e00-\u9fff]", x) for x in s["chinese"]), s["chinese"]


# criteria 15.19 and 15.22: money out by hand, divided into parts, with a computer, and with the bank line that shows its amount already
def test_a_transaction_is_divided_and_takes_the_bank_line_that_shows_its_amount(seen):
    s = seen.get("steps")
    assert s and "failed" not in seen, seen.get("failed")
    s = s["entry"]
    assert s["empty"] == [False, "Choose the account of the money.", "account", ["line-k1"], 0]
    assert s["nothing"] == [False, "Enter an amount above 0.00.", "amount"]
    assert s["filled"] == [True, ["CAD 113.00", "CAD 100.00", "CAD 13.00"], "", "/app/entries/out/check", True]
    assert s["quiet"] == 0  # nothing is counted from the words
    assert s["two"] == [True, "k2.account", "1", "Synthetic paper"]
    assert s["part"] == "Enter an amount, for example 120.00."
    assert s["parts"] == [True, "63.00", False, "Choose an account.", "k2.account"]  # the first part takes the rest
    assert s["computer"] == [True, "k2.account", "50", False, "Enter the first day of use.", "k2.in_service"] and s["right"] is True
    assert s["dropped"] == [True, "k2", True, True]
    assert s["fits"] is True and s["taken"] == [True, True, True, [True, True, True], True, "Synthetic paper", True]  # what the bank shows is not typed over
    assert len(s["chinese"]) == 3 and all(re.search(r"[\u4e00-\u9fff]", x) for x in s["chinese"]), s["chinese"]


# criterion 15.21: 100.10 against 100.00 is 0.10 apart; the difference follows what is typed
def test_a_journal_shows_the_difference_of_its_two_sides_while_a_person_types(seen):
    s = seen.get("steps")
    assert s and "failed" not in seen, seen.get("failed")
    s = s["journal"]
    assert s["first"] == [["CAD 100.10", "CAD 100.00", "CAD 0.10"], True]  # two lines are the least
    assert s["even"] == [True, ["CAD 100.10", "CAD 100.10", "CAD 0.00"], "/app/entries/journal/check", True]
    assert s["third"] == [True, "k3.account", 3, False, "Choose an account."]
    assert s["dollars"] == [True, "USD"]


# criterion 15.27: an account below another one takes over its group and code; a code of another group is refused beside the field, and a change asks for its reason
def test_an_account_takes_over_the_group_and_the_code_of_the_account_above(seen):
    s = seen.get("steps")
    assert s and "failed" not in seen, seen.get("failed")
    s = s["account"]
    assert s["empty"] == [False, "Enter the name of the account.", "Choose the group of the account.", "name", 0]
    assert s["below"] == [True, "8810", "", ["8810"], "parent", "Synthetic paper", 1, "/app/accounts/check", "1", True]  # the name asks for nothing, the cursor stays
    assert s["short"] == ["A CRA code has four digits.", False, "code"]
    assert s["other"] == [True, "1002 is an asset code. The group is Costs.", "1002"]
    assert s["asks"] == [True, "2", False, "Enter the reason, at least 3 characters.", "reason"]
    assert s["right"] == [True, "2"]
    assert len(s["chinese"]) == 3 and all(re.search(r"[\u4e00-\u9fff]", x) for x in s["chinese"]), s["chinese"]


# criterion 17.1, field rule F-512: the days of a report are checked beside their fields, and a question that was typed keeps nobody on the page
def test_the_question_of_a_report_names_a_missing_day_and_two_days_in_the_wrong_order(seen):
    s = seen.get("steps")
    assert s and "failed" not in seen, seen.get("failed")
    s = s["report"]
    assert s["none"] == ["Enter the day.", False, "to"]
    assert s["order"] == ["The last day is before the first.", False, "to"]
    assert s["right"] == ["", True, False, True]
    assert re.search(r"[\u4e00-\u9fff]", s["chinese"]) and "last day" not in s["chinese"]


# criteria 17.27 to 17.29: the charts of the internal reports stand on a screen of every width, draw every line of their table, and no mark below the axis lies over the next one
def test_the_charts_draw_every_line_and_their_marks_stand_beside_one_another(seen):
    drawn = {}
    assert [(where(w), w["cut"]) for w in seen["windows"] if w["name"].startswith("inside ") and w["width"] >= 1100 and w["cut"]] == []  # no table of these reports is wider than its place on a wide screen
    for w in seen["windows"]:
        for c in w["charts"]:
            assert (c["near"], c["out"]) == ([], []), (where(w), c)
            assert c["wide"] >= 150, (where(w), c)
        if w["charts"]:
            drawn.setdefault((w["name"], w["width"] > 480), []).append([(c["drawn"], c["marks"]) for c in w["charts"]])
    # a year of twelve months has twelve marks and its year, on a phone each second month; seven months to date; of thirteen weeks each third one is named
    want = {"inside YEAR": [(3, 0)], "inside MONTHS": [(12, 13)], "inside COSTS": [(3, 0)], "inside CUSTOMERS": [(3, 0)], "inside CASH": [(7, 8), (13, 5)], "inside OPEN": [(5, 0)]}
    assert {k: v[0] for k, v in drawn.items()} == {**{(k, True): v for k, v in want.items()}, **{(k, False): v for k, v in want.items()}, ("inside MONTHS", False): [(12, 7)]}
    assert all(len(v) == (4 if wide else 5) and v.count(v[0]) == len(v) for (_, wide), v in drawn.items())


# criteria 17.30, 17.31 and 17.33, field rules F-522 to F-527: months and shares are checked beside their fields; 0 is a number of shares, and a plan without its day is not sent
def test_the_plan_of_a_dividend_checks_its_months_its_shares_and_its_day(seen):
    s = seen.get("steps")
    assert s and "failed" not in seen, seen.get("failed")
    s = s["dividend"]
    wrong = "Enter a number with at most 4 decimals."
    assert (s["months"], s["corrected"]) == ("Enter 1 to 12 months.", "")
    assert s["share"] == [[wrong, True], False, "shares_1_number"]
    assert s["day"] == [["", False], "Enter the day of payment.", False, "pay_day"]
    assert s["right"] == ["", True]
    assert re.search(r"[\u4e00-\u9fff]", s["chinese"]) and "decimals" not in s["chinese"]
