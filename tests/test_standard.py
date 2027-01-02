# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7 and the full pass (R-278, R-279, R-289; criteria 5.37, 5.38 and 22.14; OD-175): the list of the standard, docs/design/TFAI_NEXT7_Standard_List.csv, against the program.
A real browser opens every page of worker/test/all_pages.mjs, one group after the other (worker/test/standard_run.mjs). Every page, button, field, link and figure that it finds stands in the list with its expected
result and its test, and the list has none that the browser does not find; every step that the Worker takes has its button; every page of the program stands in the list
with "MEETS" or with what is missing. The keyboard reaches every button, link and field, and Enter asks for the address in the list. Every page is measured in three
languages, three styles and three widths. What is wrong in a field stands beside it, in the language of the page. Synthetic data only."""
import csv
import json
import os
import re
import shutil
import subprocess
from pathlib import Path

import pytest

from .test_worker import WORKER

ROOT = Path(__file__).resolve().parents[1]
LIST = ROOT / "docs/design/TFAI_NEXT7_Standard_List.csv"
RULES = ROOT / "docs/design/TFAI_R1B_Field_Rule_Table.csv"
EVIDENCE = ROOT / "ci-evidence"
COLUMNS = ["Kind", "Name", "Does", "Pages", "Rule", "Expected", "Test", "Standard"]
KINDS = {"PAGE", "BUTTON", "FIELD", "LINK", "FIGURE"}  # what the browser finds; VIEW and STEP come from the sources of the Worker


def rows():
    with LIST.open(encoding="utf-8", newline="") as f:
        read = csv.DictReader(f)
        assert read.fieldnames == COLUMNS
        return list(read)


@pytest.fixture(scope="module")
def seen(tmp_path_factory):
    assert shutil.which("google-chrome") or shutil.which("google-chrome-stable") or shutil.which("chromium"), "no browser on this machine"
    home = tmp_path_factory.mktemp("standard")
    text = (WORKER / "test/all_pages.mjs").read_text(encoding="utf-8")
    groups = re.findall(r"(\w+): [A-Z]\w*", re.search(r"export const GROUPS = \{([^}]*)\}", text)[1])
    assert {"step7", "files"} <= set(groups)
    got = {"steps": [], "windows": 0}
    items = {}
    for group in groups:
        out = home / f"{group}.json"
        ran = subprocess.run(["node", "--import", "./test/register.mjs", "test/standard_run.mjs", str(out), group], cwd=WORKER, env=dict(os.environ), capture_output=True, text=True, timeout=1500, check=False)
        assert ran.returncode == 0 and out.exists(), (group, ran.stderr[-4000:])
        one = json.loads(out.read_text(encoding="utf-8"))
        got["steps"], got["windows"] = one["steps"], got["windows"] + one["windows"]
        for k in ("pages", "presses", "keyboard", "looks", "errors", "faults"):
            got.setdefault(k, []).extend(one[k])
        for x in one["items"]:
            items.setdefault((x["kind"], x["name"], x["does"]), {**x, "pages": []})["pages"].extend(x["pages"])
    got["items"] = list(items.values())
    if EVIDENCE.is_dir():
        (EVIDENCE / "standard_seen.json").write_text(json.dumps(got, indent=1, ensure_ascii=False), encoding="utf-8")
    return got


def key(x):
    return x["Kind"], x["Name"], x["Does"]


# 22.14
def test_the_list_and_the_program_name_the_same_pages_buttons_fields_links_and_figures(seen):
    found = {(x["kind"], x["name"], x["does"]): x for x in seen["items"]}
    listed = {key(x): x for x in rows() if x["Kind"] in KINDS}
    missing = [f"+ {' | '.join(k)} | {'; '.join(x['pages'])}{' | ' + x['check'] if x.get('check') else ''}" for k, x in found.items() if k not in listed]
    gone = [f"- {' | '.join(k)}" for k in listed if k not in found]
    moved = [f"~ {' | '.join(k)} | {'; '.join(found[k]['pages'])}" for k, x in listed.items() if k in found and set(x["Pages"].split("; ")) != set(found[k]["pages"])]
    if missing or gone or moved:
        pytest.fail("\n".join([f"{len(missing)} not in the list, {len(gone)} not in the program, {len(moved)} on other pages", *missing, *gone, *moved]), pytrace=False)


def test_the_list_has_one_line_for_each_and_every_line_is_complete():
    lines = rows()
    assert lines and len({key(x) for x in lines}) == len(lines)
    rules = {x["Rule_ID"] for x in csv.DictReader(RULES.open(encoding="utf-8-sig", newline=""))}
    for x in lines:
        assert x["Kind"] in KINDS | {"VIEW", "STEP"} and x["Name"] and x["Expected"], x
        assert x["Standard"] == "MEETS" or x["Standard"].startswith("NOT YET: "), x
        assert x["Test"] or x["Standard"].startswith("NOT YET: "), x  # what has no test does not meet the standard
        assert all(r in rules for r in x["Rule"].split("; ") if r), x


# each line names a test that exists: a file and the title in it
def test_every_test_that_the_list_names_exists():
    texts = {}
    wrong = []
    for name in sorted({t for x in rows() for t in x["Test"].split("; ") if t}):
        py = re.fullmatch(r"(tests/test_\w+\.py)::(test_\w+)", name)
        js = re.fullmatch(r"(worker/test/\w+\.test\.mjs): (.+)", name)
        file, title = (py or js).groups() if py or js else (None, None)
        if file and file not in texts:
            texts[file] = (ROOT / file).read_text(encoding="utf-8") if (ROOT / file).exists() else ""
        if not file or (f"def {title}(" if py else f"test('{title}") not in texts[file].replace("\\'", "'"):
            wrong.append(name)
    assert wrong == []


def test_every_step_that_the_program_takes_has_its_button(seen):
    lines = rows()
    shown = {x["Does"].split("?")[0].split("#")[0].removeprefix("POST ") for x in lines if x["Kind"] == "BUTTON" and x["Does"].startswith("POST ")}
    apart = {x["Name"] for x in lines if x["Kind"] == "STEP"}
    assert shown.isdisjoint(apart)
    assert sorted(set(seen["steps"]) - shown - apart) == [] and sorted(apart - set(seen["steps"])) == []


def test_every_page_of_the_program_stands_in_the_list_with_its_state():
    text = (ROOT / "worker/src/web.js").read_text(encoding="utf-8")
    part = text[text.index("function viewOf(path) {"):text.index("// the entry of the menu that a page belongs to")]
    views = set(re.findall(r"return \{ name: '(\w+)' \}", part)) | set(re.findall(r"(\w+): path\.match\(", part))
    listed = {x["Name"] for x in rows() if x["Kind"] == "VIEW"}
    assert len(views) > 40 and views == listed, (sorted(views - listed), sorted(listed - views))


# 5.38
def test_every_link_and_button_does_what_its_line_says_when_the_keyboard_presses_it(seen):
    assert len(seen["presses"]) > 1000
    bad = []
    for x in seen["presses"]:
        want, got = x.get("want", ""), x["got"]
        right = (x.get("safe") if got == "outside" else got in ("opens and shuts",) if x["tag"] == "SUMMARY" else got in ("changes the page",) if not want else
                 x.get("gives") == "add" if got == "changes the page" else got == want or (got == "the place on this page" and "#" in want))
        if not right:
            bad.append(f"{x['page']} | {x['tag']} {x['says']} | {want} | {got} | {'; '.join(x.get('turns', []))[:200]}")
    assert seen["errors"] == [], json.dumps(seen["errors"])[:3000]
    if bad:
        pytest.fail("\n".join([f"{len(bad)} of {len(seen['presses'])}", *bad]), pytrace=False)


def test_the_keyboard_reaches_every_link_button_and_field(seen):
    assert {x["page"] for x in seen["keyboard"]} == set(seen["pages"])
    assert [(x["page"], x["missing"][:5]) for x in seen["keyboard"] if x["missing"]] == []


# 5.37
@pytest.mark.parametrize("what", ["sideways", "cut", "over", "pale"])
def test_no_page_hides_a_text_in_any_language_style_or_width(seen, what):
    assert seen["windows"] == len(seen["pages"]) * 3 * 3 * 3
    bad = [f"{x['page']} | {x['lang']} | style {x['look']} | {x['width']} | {x[what]}" for x in seen["looks"] if (x[what] > 0 if what == "sideways" else x[what])]
    if bad:
        pytest.fail("\n".join([f"{len(bad)} of {seen['windows']}", *bad[:200]]), pytrace=False)


# R-289: each field that the page script checks says what is wrong beside itself, in the language of the page and not in the words of the browser
def test_every_field_says_beside_itself_what_is_wrong(seen):
    assert len(seen["faults"]) > 50
    cjk = re.compile(r"[\u4e00-\u9fff]")
    bad = [f"{x['page']} | {x['lang']} | {x['name']} | {x['what']} | {x['says']}" for x in seen["faults"]
           if not x["refused"] or not x["says"].strip() or not x["near"] or x["generic"] or (x["lang"] != "en") != bool(cjk.search(x["says"]))]
    browser = [f"{x['page']} | {x['says']} | {t}" for x in seen["presses"] for t in x.get("turns", []) if ": (browser) " in t or t.endswith(": ")]
    if bad or browser:
        pytest.fail("\n".join([f"{len(bad)} of {len(seen['faults'])} fields, {len(browser)} presses", *sorted(set(bad)), *sorted(set(browser))]), pytrace=False)
