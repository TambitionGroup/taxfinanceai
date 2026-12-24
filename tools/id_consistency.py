#!/usr/bin/env python3
"""Requirement ID consistency check (FSD 1.0 FU-13, FU-14; REL-005).

1. Every requirement ID cited in code, migrations, SQL, tests, Skill packages and the Worker (connector) exists in the
   requirement register (rev 1.0, ``docs/rereview/stage1/TFAI_BRS_ReReview_Register.csv``). An ID is a register family
   followed by three digits (``OPS-002``, ``SET-001.D``); every argument of a ``@pytest.mark.req`` marker and every
   ID-shaped part of a test name (``test_ops_999_…``) must exist too. An unknown ID fails the check.
2. The R1 trace file ``docs/design/TFAI_RTM_R1_Trace.csv`` is derived from the repository: for every R1a and R1b row
   of the approved RTM, the code files that cite the ID (Code_Ref) and the tests that carry it in a ``req`` marker or,
   for the Worker's node tests, in the test title (Test_Ref). The approved v1.0 RTM itself is not edited; the release
   PR shows the diff of this file. ``--write`` regenerates it; the check fails when it is out of date.
   TFAI-DEC-R1B-002 brings requirements of other releases, or further parts of a requirement, into R1b: each row of
   its map (``docs/design/TFAI_R1B_Full_Acceptance_Criteria.csv``) follows as a row of its own with its packets.
3. ``--pre-deployment R1a`` (the release record's PRE_DEPLOYMENT stage) also requires a Code_Ref and a Test_Ref for
   every row of that release; ``--work-packet WP-00`` limits this to one packet's rows.

Exit status 0 when every requested check passes, 1 otherwise.
"""
from __future__ import annotations

import argparse
import ast
import csv
import io
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REGISTER = "docs/rereview/stage1/TFAI_BRS_ReReview_Register.csv"
RTM = "docs/rereview/stage1/TFAI_Requirements_Traceability_Matrix.csv"
SUPPLEMENT = "docs/design/TFAI_R1B_Full_Acceptance_Criteria.csv"
TRACE = "docs/design/TFAI_RTM_R1_Trace.csv"
TRACE_HEADER = ("Requirement_ID", "Delivery_Release", "Work_Packet", "Code_Ref", "Test_Ref")
TRACED_RELEASES = ("R1a", "R1b")
# Where requirement IDs are cited by the product and its tests (docs are not scanned: they cite IDs by design)
CODE_DIRS = ("api", "banking", "core", "delivery", "exceptions", "ledger", "operations", "proposals", "skills", "sources",
             "tenancy", "tfai_site", "workpapers", "workspace", "worker/src", "tools", "ops", "release")
TEST_DIRS = ("tests", "worker/test")
SUFFIXES = (".py", ".sql", ".js", ".mjs", ".sh", ".toml", ".json", ".html")
# R0 release records (generated evidence) and the re-baseline generator, whose data holds the whole register
SKIP = re.compile(r"^(release/20\d{6}T|tools/rebaseline/|tools/historical/)")


def register_ids(root: Path) -> set[str]:
    with (root / REGISTER).open(encoding="utf-8") as f:
        return {r["Requirement_ID"] for r in csv.DictReader(f)}


def id_pattern(ids: set[str]) -> re.Pattern:
    fams = sorted({re.match(r"[A-Z]+", i).group(0) for i in ids}, key=len, reverse=True)
    return re.compile(r"\b(?:" + "|".join(fams) + r")-[0-9]{3}(?:\.[A-Z])?\b")


def name_pattern(ids: set[str]) -> re.Pattern:
    fams = sorted({re.match(r"[A-Z]+", i).group(0).lower() for i in ids}, key=len, reverse=True)
    return re.compile(r"(?:^|_)(" + "|".join(fams) + r")_?([0-9]{3})(?=_|$)")


def tracked(root: Path, dirs) -> list[str]:
    """Repository files under ``dirs`` (tracked, or new and not ignored) with a scanned suffix."""
    out = subprocess.run(["git", "-C", str(root), "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--",
                          *dirs], capture_output=True, text=True, check=True).stdout.split("\0")
    return sorted(f for f in out if f and f.endswith(SUFFIXES) and not SKIP.match(f) and (root / f).is_file())


def req_markers(path: Path) -> list[tuple[str, list[str]]]:
    """(test name or '<module>', IDs) for every ``pytest.mark.req(...)`` in a test module."""
    tree = ast.parse(path.read_text(encoding="utf-8"))

    def ids_of(node):
        found = []
        for call in ast.walk(node):
            if isinstance(call, ast.Call) and isinstance(call.func, ast.Attribute) and call.func.attr == "req" \
                    and isinstance(call.func.value, ast.Attribute) and call.func.value.attr == "mark":
                found += [a.value for a in call.args if isinstance(a, ast.Constant) and isinstance(a.value, str)]
        return found
    out = []
    module_level = []
    for node in tree.body:
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and node.name.startswith("test"):
            out.append((node.name, ids_of(ast.Module(body=node.decorator_list, type_ignores=[]))))
        elif isinstance(node, ast.Assign) and any(isinstance(t, ast.Name) and t.id == "pytestmark" for t in node.targets):
            module_level += ids_of(node)
    if module_level:
        names = [n for n, _ in out]
        out = [(n, ids + module_level) for n, ids in out] if names else [("<module>", module_level)]
    return out


def scan(root: Path = ROOT) -> dict:
    """Unknown IDs and the references of every known ID."""
    ids = register_ids(root)
    pat, npat = id_pattern(ids), name_pattern(ids)
    unknown, code_refs, test_refs = [], {}, {}
    for f in tracked(root, CODE_DIRS):
        for m in pat.finditer((root / f).read_text(encoding="utf-8", errors="replace")):
            if m.group(0) in ids:
                code_refs.setdefault(m.group(0), set()).add(f)
            else:
                unknown.append(f"{f}: unknown requirement ID {m.group(0)}")
    for f in tracked(root, TEST_DIRS):
        text = (root / f).read_text(encoding="utf-8", errors="replace")
        for m in pat.finditer(text):
            if m.group(0) not in ids:
                unknown.append(f"{f}: unknown requirement ID {m.group(0)}")
            elif f.endswith(".mjs"):
                titles = re.findall(r"""\b(?:test|it|describe)\(\s*(['"`])(.*?)\1""", text)
                if any(m.group(0) in t for _, t in titles):
                    test_refs.setdefault(m.group(0), set()).add(f)
        if f.endswith(".py") and Path(f).name.startswith("test_"):
            for name, marked in req_markers(root / f):
                for i in marked:
                    if i in ids:
                        test_refs.setdefault(i, set()).add(f"{f}::{name}")
                    else:
                        unknown.append(f"{f}::{name}: unknown requirement ID {i} in a req marker")
                for fam, num in npat.findall(name):
                    i = f"{fam.upper()}-{num}"
                    if i not in ids:
                        unknown.append(f"{f}::{name}: unknown requirement ID {i} in the test name")
    return {"unknown": sorted(set(unknown)), "code": code_refs, "test": test_refs}


def rtm_rows(root: Path = ROOT) -> list[dict]:
    with (root / RTM).open(encoding="utf-8") as f:
        return [r for r in csv.DictReader(f) if r["Delivery_Release"] in TRACED_RELEASES]


def supplement_rows(root: Path = ROOT) -> list[dict]:
    """The requirements and parts TFAI-DEC-R1B-002 brings into R1b, as rows of the RTM."""
    path = root / SUPPLEMENT
    if not path.is_file():
        return []
    ids = register_ids(root)
    with path.open(encoding="utf-8") as f:
        rows = list(csv.DictReader(f))
    for r in rows:
        if r["Requirement_ID"] not in ids or r["Delivery_Release"] not in TRACED_RELEASES or not r["Work_Packet"].strip() \
                or not r["Acceptance_Criterion"].strip():
            raise SystemExit(f"{SUPPLEMENT}: row {r['Requirement_ID']} names no requirement of the register, no traced "
                             "release, no work packet or no criterion")
    return [{**r, "Milestones": r["Work_Packet"]} for r in rows]


def render_trace(root: Path, refs: dict) -> str:
    buf = io.StringIO()
    w = csv.writer(buf, lineterminator="\n")
    w.writerow(TRACE_HEADER)
    for r in rtm_rows(root) + supplement_rows(root):
        i = r["Requirement_ID"]
        w.writerow([i, r["Delivery_Release"], r["Milestones"], ";".join(sorted(refs["code"].get(i, ()))),
                    ";".join(sorted(refs["test"].get(i, ())))])
    return buf.getvalue()


def pre_deployment_gaps(trace_text: str, release: str, work_packet: str | None = None) -> list[str]:
    gaps = []
    for r in csv.DictReader(io.StringIO(trace_text)):
        if r["Delivery_Release"] != release or (work_packet and work_packet not in r["Work_Packet"].split("/")):
            continue
        missing = [k for k in ("Code_Ref", "Test_Ref") if not r[k].strip()]
        if missing:
            gaps.append(f"{r['Requirement_ID']} ({r['Work_Packet']}): no {' and no '.join(missing)}")
    return gaps


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--write", action="store_true", help=f"regenerate {TRACE}")
    ap.add_argument("--pre-deployment", metavar="RELEASE", choices=TRACED_RELEASES)
    ap.add_argument("--work-packet", metavar="WP")
    a = ap.parse_args(argv)
    res = scan(ROOT)
    text = render_trace(ROOT, res)
    failed = False
    for u in res["unknown"]:
        print(f"UNKNOWN: {u}")
        failed = True
    trace = ROOT / TRACE
    if a.write:
        trace.write_text(text, encoding="utf-8")
        print(f"wrote {TRACE}")
    elif not trace.is_file() or trace.read_text(encoding="utf-8") != text:
        print(f"STALE: {TRACE} differs from the repository (run tools/id_consistency.py --write)")
        failed = True
    if a.pre_deployment:
        for g in pre_deployment_gaps(text, a.pre_deployment, a.work_packet):
            print(f"PRE_DEPLOYMENT: {g}")
            failed = True
    print("ID_CONSISTENCY " + ("FAIL" if failed else "PASS"))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
