# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7: its pages in a real browser (R-250, R-251; criterion 16.13; section 4 of the design). The runner of GitHub has the browser; the pages are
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
    made = subprocess.run(["node", "--import", "./test/register.mjs", "test/step7_browser.mjs"], cwd=WORKER, capture_output=True, text=True, timeout=120, check=False)
    assert made.returncode == 0, made.stderr[-3000:]
    (home / "page.html").write_text(made.stdout, encoding="utf-8")
    shown = subprocess.run([browser, "--headless=new", "--no-sandbox", "--disable-gpu", f"--user-data-dir={home / 'profile'}", "--window-size=1600,1000", "--virtual-time-budget=60000", "--dump-dom",
                            (home / "page.html").as_uri()], capture_output=True, text=True, timeout=300, check=False)
    found = re.search(r'<pre id="result">(.*?)</pre>', shown.stdout, re.DOTALL)
    assert found and found.group(1), shown.stderr[-3000:]
    return json.loads(html.unescape(found.group(1)))


def where(w):
    return w["name"], w["lang"], w["width"]


def test_no_page_goes_sideways_and_no_field_lies_over_another(seen):
    assert len(seen["windows"]) == 9 * 9 + 4
    assert [(where(w), w["sideways"], w["over"]) for w in seen["windows"] if w["sideways"] > 0] == []
    assert [(where(w), w["twice"]) for w in seen["windows"] if w["twice"]] == []
    assert [(where(w), w["small"]) for w in seen["windows"] if w["small"]] == []  # 16 pixels in every field of a form, so that a phone does not zoom into it


def test_the_list_stands_beside_the_record_on_a_wide_screen_and_makes_room_on_a_phone(seen):
    both = [w for w in seen["windows"] if w["beside"]]
    assert {w["name"] for w in both} == {"customer open", "customer new", "supplier open", "product open", "tax open"}
    for w in both:
        assert w["beside"]["list"] is (w["width"] >= 1100) and (w["width"] < 1100 or w["beside"]["left"]), where(w)


def test_the_button_save_stays_in_view_and_above_the_bar_of_a_phone(seen):
    forms = [w for w in seen["windows"] if w["save"]]
    assert len({w["name"] for w in forms}) == 6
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
