#!/usr/bin/env python3
# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Choose the tests related to a change: the quick run of TFAI-DEC-DEVOPS-004.

    python3 tools/select_tests.py --base origin/main            # changes since the merge base, plus the working tree
    ops/run_tests.sh -q $(python3 tools/select_tests.py --base origin/main)

Prints the chosen test files, one per line; the reasons, and everything left out, go to standard error. Standard
library only. A quick run is a help while building and never replaces the full suite, which must pass before a merge.

The choice:
1. The guard files (GUARDS) always run: short checks that any change can break.
2. A changed test file runs. When only one or two of its lines changed (such as the schema head number, which many
   files name), it comes after the files that test the change itself.
3. A changed product file brings the test files that name what changed: the database functions around the changed
   lines and their tools, the tool of a contract, the Node tests of a Worker or Apps Script source, or the file
   itself. A name used by few test files counts for more than a name used by many.
4. The files are taken in that order until the time budget is used (tests/test_durations.csv, seconds per file).
   What does not fit is listed and waits for the full run.

    python3 tools/select_tests.py --named "tests/test_x.py tests/test_y.py::test_z"

checks the names that a person or a reviewer gave to a run by hand (TFAI-DEC-DEVOPS-006) and prints them, one per line.
"""
import argparse
import csv
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DURATIONS = "tests/test_durations.csv"
GUARDS = ("tests/test_static_inventory.py", "tests/test_wp00_scope_guard.py", "tests/test_b11_inventory.py",
          "tests/test_select_tests.py", "tests/test_wp00_id_consistency.py")
BUDGET_S = 240       # seconds of test time as recorded in DURATIONS
UNKNOWN_S = 15       # a test file without a recorded duration
FEW_LINES = 2        # a test file with at most this many changed lines is a small change (rule 2)
FUNCTION = re.compile(r"CREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\s+(?:\w+\.)?(\w+)", re.I)
NAMED = re.compile(r"(tests/test_\w+\.py)(?:::\w+){0,2}", re.A)
HUNK = re.compile(r"^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@")


def git(*args, root=ROOT):
    return subprocess.run(["git", *args], cwd=root, capture_output=True, text=True, check=True).stdout


def changed_lines(base, head=None, root=ROOT):
    """{path: changed line numbers of the new version} from ``base`` to ``head``, or to the working tree with its new
    files when no head is given."""
    out, path = {}, None
    for line in git("diff", "--unified=0", "--no-renames", "--no-ext-diff", "--no-color", "--src-prefix=a/",
                    "--dst-prefix=b/", base, *([head] if head else []), "--", root=root).splitlines():
        if line.startswith("diff --git a/"):
            path = line[len("diff --git a/"):].split(" b/", 1)[0]
            out[path] = []
        elif path and (m := HUNK.match(line)):
            start, count = int(m[1]), int(m[2] or 1)
            out[path].extend(range(start, start + max(count, 1)))
    if head:
        return out
    for path in git("ls-files", "--others", "--exclude-standard", root=root).splitlines():
        out[path] = list(range(1, len((root / path).read_bytes().splitlines()) + 1))
    return out


def changed_functions(text, lines):
    """The database functions of a SQL (or migration) text that hold the changed lines."""
    starts = [(text.count("\n", 0, m.start()) + 1, m[1]) for m in FUNCTION.finditer(text)]
    return {max((s for s in starts if s[0] <= n), default=(0, None))[1] for n in lines} - {None}


def content(path, head, root=ROOT):
    """The new version of a changed file; empty when the change removed it."""
    if head:
        return subprocess.run(["git", "show", f"{head}:{path}"], cwd=root, capture_output=True).stdout.decode(
            "utf-8", "replace")
    file = root / path
    return file.read_text(encoding="utf-8", errors="replace") if file.is_file() else ""


def names_of(path, lines, head=None, root=ROOT):
    """What a test that covers this product file would name."""
    p = Path(path)
    names = {p.name}
    if path.startswith("contracts/tools/"):
        names.add(p.stem)
    elif p.suffix == ".sql" or "/migrations/" in path:
        for f in changed_functions(content(path, head, root), lines):
            names |= {f, re.sub(r"_do$", "", f.removeprefix("tfai_"))}
    elif p.suffix == ".py":
        names |= {p.stem} if "/management/commands/" in path else {".".join(p.with_suffix("").parts)}
    elif path.startswith(("worker/src/", "agent/")):   # the Node tests that import the source
        names |= {t.name for t in (root / "worker" / "test").glob("*.test.mjs")
                  if p.name in t.read_text(encoding="utf-8")}
    return names


def durations(root=ROOT):
    path = root / DURATIONS
    if not path.is_file():
        return {}
    with path.open(encoding="utf-8", newline="") as fh:
        return {r["Test_File"]: float(r["Seconds"]) for r in csv.DictReader(fh)}


def select(changes, head=None, root=ROOT, budget=BUDGET_S):
    """(chosen [(file, reason)], left out [(file, reason)], product files that no test names)."""
    tests = {f"tests/{p.name}": p.read_text(encoding="utf-8") for p in sorted((root / "tests").glob("test_*.py"))}
    rank, why = Counter(), defaultdict(list)

    def add(test, score, reason):
        rank[test] += score
        why[test].append(reason)

    unnamed = []
    for path, lines in changes.items():
        if path in tests:
            add(path, 1000 if len(lines) > FEW_LINES else 0.001, f"changed ({len(lines)} lines)")
            continue
        if path.startswith("tests/") and path.endswith(".py"):   # a helper: the tests that import it
            names = {f".{Path(path).stem} import", f"tests.{Path(path).stem} import"}
        elif path == DURATIONS or path.startswith("evidence/"):
            continue
        else:
            names = names_of(path, lines, head, root)
        found = False
        for name in sorted(names):
            pattern = re.compile(r"(?<![\w-])" + re.escape(name) + r"(?!\w)")
            hits = [t for t, text in tests.items() if pattern.search(text)]
            found = found or bool(hits)
            for t in hits:
                add(t, 1 / len(hits), name)
        if not found:
            unnamed.append(path)

    cost, chosen, left, used = durations(root), [], [], 0.0
    for test in GUARDS:
        if test in tests:
            chosen.append((test, "guard"))
            used += cost.get(test, UNKNOWN_S)
    for test in sorted(rank, key=lambda t: (-rank[t], t)):
        if test in GUARDS:
            continue
        seconds, reason = cost.get(test, UNKNOWN_S), ", ".join(why[test][:4])
        if used + seconds <= budget:
            chosen.append((test, reason))
            used += seconds
        else:
            left.append((test, f"{reason}; {seconds:.0f} s"))
    return chosen, left, unnamed


def named(text, root=ROOT):
    """The tests named in a text, sorted; ValueError for a name that is no test file (or a test in one)."""
    names = sorted(set(text.replace(",", " ").split()))
    bad = [n for n in names if not (m := NAMED.fullmatch(n)) or not (root / m[1]).is_file()]
    if bad or not names:
        raise ValueError("not a test of this commit: " + (" ".join(bad) or "(no name)")
                         + "; write tests/test_x.py or tests/test_x.py::test_name, without parameters")
    return names


def write_durations(reports, root=ROOT):
    """Refresh DURATIONS from the JUnit files of a full run."""
    total = Counter()
    for report in reports:
        for case in ET.parse(report).iter("testcase"):
            total["tests/" + case.get("classname").split(".")[1] + ".py"] += float(case.get("time"))
    with (root / DURATIONS).open("w", encoding="utf-8", newline="") as fh:
        out = csv.writer(fh, lineterminator="\n")
        out.writerow(["Test_File", "Seconds"])
        out.writerows((t, f"{s:.1f}") for t, s in sorted(total.items()))


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--base", help="commit to compare with; its merge base with HEAD is used")
    ap.add_argument("--head", help="commit that holds the change; without it, the working tree")
    ap.add_argument("--budget", type=float, default=BUDGET_S, help=f"seconds of recorded test time ({BUDGET_S})")
    ap.add_argument("--write-durations", nargs="+", metavar="JUNIT_XML", help=f"refresh {DURATIONS} and stop")
    ap.add_argument("--named", metavar="TESTS", help="check these names, print them one per line and stop")
    a = ap.parse_args(argv)
    if a.named is not None:
        try:
            print("\n".join(named(a.named)))
        except ValueError as e:
            print(f"refused: {e}", file=sys.stderr)
            return 2
        return 0
    if a.write_durations:
        write_durations(a.write_durations)
        return 0
    if not a.base:
        ap.error("--base is required")
    changes = changed_lines(git("merge-base", a.base, a.head or "HEAD").strip(), a.head)
    chosen, left, unnamed = select(changes, a.head, budget=a.budget)
    err = [f"{len(changes)} changed files; quick run of {len(chosen)} test files"]
    err += [f"  run   {t}  ({r})" for t, r in chosen]
    err += [f"  LEFT FOR THE FULL RUN  {t}  ({r})" for t, r in left]
    err += [f"  no test names {p}" for p in unnamed]
    print("\n".join(err), file=sys.stderr)
    print("\n".join(sorted(t for t, _ in chosen)))   # the order of the full suite
    return 0


if __name__ == "__main__":
    sys.exit(main())
