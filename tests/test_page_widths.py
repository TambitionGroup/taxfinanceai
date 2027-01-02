"""Step 6, criterion 5.24 (R-223): the page Decisions in a real browser, in windows of 1,440, 1,100, 390 and 360 pixels and in the three languages. The
runner of GitHub has the browser; the page is made by the view and the style sheet of the Worker, with invented values and without a server."""
from __future__ import annotations

import html
import json
import re
import shutil
import subprocess

import pytest

from tests.test_worker import WORKER


@pytest.fixture(scope="module")
def windows(tmp_path_factory):
    browser = next((b for b in ("google-chrome", "google-chrome-stable", "chromium") if shutil.which(b)), None)
    assert browser, "no browser on this machine"
    home = tmp_path_factory.mktemp("widths")
    made = subprocess.run(["node", "--import", "./test/register.mjs", "test/page_widths.mjs"], cwd=WORKER, capture_output=True, text=True, timeout=60)
    assert made.returncode == 0, made.stderr[-3000:]
    (home / "page.html").write_text(made.stdout, encoding="utf-8")
    seen = subprocess.run([browser, "--headless=new", "--no-sandbox", "--disable-gpu", f"--user-data-dir={home / 'profile'}", "--window-size=1600,1000", "--virtual-time-budget=10000", "--dump-dom",
                           (home / "page.html").as_uri()], capture_output=True, text=True, timeout=120)
    found = re.search(r'<pre id="result">(.*?)</pre>', seen.stdout, re.S)
    assert found and found.group(1), seen.stderr[-3000:]
    return json.loads(html.unescape(found.group(1)))


def test_the_evidence_stands_beside_the_question_and_the_buttons_stay_in_view(windows):
    wide = [w for w in windows if w["width"] >= 1100]
    assert len(windows) == 12 and len(wide) == 6
    for w in wide:
        where = (w["lang"], w["width"])
        assert w["act"]["right"] <= w["proof"]["left"], (where, w)
        assert w["proof"]["width"] > 0.45 * (w["proof"]["right"] - w["act"]["left"]), (where, w)
        assert w["tall"] > 1500 and 0 <= w["late"]["top"] and w["late"]["bottom"] <= 900, (where, w)


def test_on_a_phone_all_stands_in_one_column(windows):
    for w in (x for x in windows if x["width"] < 400):
        assert w["act"]["top"] >= w["proof"]["bottom"] - 1 and w["proof"]["width"] > w["width"] - 90 and w["named"], w


def test_nothing_is_cut_off_and_no_line_is_too_long(windows):
    assert [(w["lang"], w["width"], w["sideways"], w["over"]) for w in windows if w["sideways"] > 0] == []
    assert [(w["lang"], w["width"], w["chars"]) for w in windows if w["chars"] > 80] == []
