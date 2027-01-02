# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Pictures of the papers and pages of step 7, made by a real browser (worker/test/pictures.mjs; R-278, R-279, criterion 5.36). They go to ci-evidence/pictures, which GitHub keeps
with the run; a run that was started for them by name also prints them, as base64 lines "PICTURE <file> <n>/<of> <part>", so that they can be looked at where only the log can be read.
A helper, not a test. Synthetic data only."""
from __future__ import annotations

import base64
import json
import shutil
import subprocess
from pathlib import Path

from .test_worker import WORKER

EVIDENCE = Path(__file__).resolve().parents[1] / "ci-evidence"
PART = 8000


def asked_for(name):
    """The run was started by name for this file (.github/workflows/ci.yml writes down what it runs)."""
    chosen = EVIDENCE / "tests.txt"
    return chosen.is_file() and not (EVIDENCE / "quick_choice.txt").exists() and name in chosen.read_text(encoding="utf-8")


def draw(capsys, home, label, name, *args):
    """Runs the browser; the pictures go to the evidence under this label. What was measured."""
    out = home / label
    res = subprocess.run(["node", "--import", "./test/register.mjs", "test/pictures.mjs", *map(str, args), str(out)], cwd=WORKER, capture_output=True, text=True, timeout=900, check=False)
    assert res.returncode == 0, res.stdout[-2000:] + res.stderr[-4000:]
    r = json.loads(res.stdout.strip().splitlines()[-1])
    assert r["errors"] == [] and r["files"] and {f["file"] for f in r["files"]} == {p.name for p in out.glob("*.jpg")}
    if EVIDENCE.is_dir():
        (EVIDENCE / "pictures").mkdir(exist_ok=True)
        for p in out.glob("*.jpg"):
            shutil.copy(p, EVIDENCE / "pictures" / f"{label}-{p.name}")
        (EVIDENCE / "pictures" / f"{label}.json").write_text(json.dumps(r, ensure_ascii=False, indent=1), encoding="utf-8")
    if asked_for(name):
        with capsys.disabled():
            print(f"\nPICTURES {label} {json.dumps(r, ensure_ascii=False)}")
            for f in r["files"]:
                text = base64.b64encode((out / f["file"]).read_bytes()).decode()
                n = -(-len(text) // PART)
                for i in range(n):
                    print(f"PICTURE {label}-{f['file']} {i + 1}/{n} {text[i * PART:(i + 1) * PART]}")
    return r["said"]


def papers(capsys, home, label, name, rows):
    """Every page of these papers: [(report, name, specification, logo)]. None is wider than the sheet, none of its own pages is higher, and the printer makes as many."""
    given = home / f"{label}.json"
    given.write_text(json.dumps([{"report": r[0], "name": r[1], "spec": r[2], "logo": r[3]} for r in rows], ensure_ascii=False), encoding="utf-8")
    said = draw(capsys, home, label, name, "papers", given)
    assert [s["name"] for s in said] == [r[1] for r in rows]
    assert [(s["name"], s["wider"], s["out"], s["broken"]) for s in said if s["wider"] > 0 or s["out"] or s["broken"]] == []
    assert [(s["name"], s["high"]) for s in said if s["pages"] and s["high"]] == []
    assert [(s["name"], s["pages"], s["sheets"]) for s in said if s["pages"] and s["pages"] != s["sheets"]] == []
    return said
