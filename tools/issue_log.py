#!/usr/bin/env python3
"""Issue log (FSD 1.0 FU-13 §16; OPS-011).

Issues are GitHub Issues of this repository with the label ``tfai-issue``. Each issue's title starts with its stable
id (``ISSUE-0001: …``) and its body holds one field table (``<!-- tfai-issue/1 -->``) with the fields of FU-13. The
index ``Engineering_Knowledge/06-Known_Issues/Issue_Log.md`` is generated from them, through a normalized snapshot
``Engineering_Knowledge/06-Known_Issues/issues.json`` (number, link, state, title and fields only; no user names or
other GitHub metadata).

Check (``tools/issue_log.py``, offline): every issue has every field; status and GitHub state agree; a FIXED,
VERIFIED or CLOSED issue names its fix and pull request and its regression evidence, and a WONT_FIX issue names the
decision; ids are unique and sequential; the index equals the one generated from the snapshot; and neither the
snapshot nor the index holds a credential or private data (e-mail addresses, record UUIDs, Drive or document ids,
Neon endpoints, long digit runs, IP addresses).

``--fetch`` refreshes the snapshot from GitHub (``gh api``, read only) and regenerates the index; ``--body`` prints
the body for a new issue from a JSON file of fields.
"""
from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPO = "TambitionGroup/taxfinanceai"
LABEL = "tfai-issue"
DIR = Path("Engineering_Knowledge") / "06-Known_Issues"
SNAPSHOT = DIR / "issues.json"
INDEX = DIR / "Issue_Log.md"
MARK = "<!-- tfai-issue/1 -->"
FIELDS = (("id", "Issue-ID"), ("detected", "Detected"), ("component", "Component"),
          ("affected_release", "Affected release"), ("severity", "Severity"), ("status", "Status"),
          ("description", "Description"), ("evidence", "Evidence"), ("root_cause", "Root cause"),
          ("workaround", "Workaround"), ("instruction_entry", "Instruction entry"),
          ("target_release", "Target release"), ("fix", "Fix and pull request"), ("test_evidence", "Test evidence"),
          ("source", "Source"))
LABELS = dict(FIELDS)
KEYS = {v: k for k, v in FIELDS}
STATUSES = ("OPEN", "WORKAROUND", "FIXED", "VERIFIED", "CLOSED", "WONT_FIX")
CLOSED_STATUSES = ("CLOSED", "WONT_FIX")
NEEDS_FIX = ("FIXED", "VERIFIED", "CLOSED", "WONT_FIX")
NEEDS_REGRESSION = ("FIXED", "VERIFIED", "CLOSED")
SEVERITIES = ("HIGH", "MEDIUM", "LOW")
ISSUE_ID = re.compile(r"^ISSUE-[0-9]{4}$")
TITLE_ID = re.compile(r"^ISSUE-[0-9]{4}:\s*")
DATE = re.compile(r"^[0-9]{4}-[0-9]{2}-[0-9]{2}$")
NONE_WORDS = {"", "-", "n/a", "na", "tbd", "todo", "?"}
PRIVATE = (
    ("a private key", re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----")),
    ("a GitHub token", re.compile(r"\b(?:ghp|gho|ghs|ghu|github_pat)_[A-Za-z0-9_]{20,}")),
    ("a cloud access key", re.compile(r"\b(?:AKIA[0-9A-Z]{16}|sk-[A-Za-z0-9]{20,}|AIza[0-9A-Za-z_-]{30,})\b")),
    ("a credential assignment", re.compile(r"(?i)\b(?:password|passwd|secret|token|api[_-]?key)\s*[:=]\s*\S{6,}")),
    ("a connection string with a password", re.compile(r"\b[a-z][a-z0-9+.-]*://[^\s:/@]+:[^\s@/]+@")),
    ("an e-mail address", re.compile(r"\b[A-Za-z0-9._%+-]+@(?!(?:[A-Za-z0-9-]+\.)*(?:invalid|example\.com|example\.org)\b)"
                                     r"[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b")),
    ("a record UUID", re.compile(r"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b")),
    ("a Drive or document id", re.compile(r"(?:docs|drive)\.google\.com/\S*?/d/[A-Za-z0-9_-]{20,}|[?&]id=[A-Za-z0-9_-]{25,}")),
    ("a Neon endpoint", re.compile(r"\bep-[a-z]+-[a-z]+-[a-z0-9]{6,}\b|\.neon\.tech\b")),
    ("a long digit run (account or SIN)", re.compile(r"(?<![0-9A-Za-z.])[0-9]{9,}(?![0-9A-Za-z])")),
    ("an IP address", re.compile(r"(?<![0-9.])(?:[0-9]{1,3}\.){3}[0-9]{1,3}(?![0-9.])")),
)


def _cell(v: str) -> str:
    return " ".join(str(v).split()).replace("|", "\\|")


def body(fields: dict) -> str:
    """The issue body: the marker and one field table."""
    lines = [MARK, "", "| Field | Value |", "|---|---|"]
    lines += [f"| {label} | {_cell(fields.get(key, ''))} |" for key, label in FIELDS]
    return "\n".join(lines) + "\n"


def parse_body(text: str) -> dict | None:
    if not text or MARK not in text:
        return None
    out = {}
    for line in text.split(MARK, 1)[1].splitlines():
        m = re.match(r"^\|\s*(.+?)\s*\|\s*(.*?)\s*\|\s*$", line)
        if m and m.group(1) in KEYS:
            out[KEYS[m.group(1)]] = m.group(2).replace("\\|", "|")
    return out


def normalize(gh_issues: list[dict]) -> list[dict]:
    """The snapshot entries of the labelled issues (pull requests excluded), ordered by issue id."""
    out = []
    for i in gh_issues:
        if "pull_request" in i or LABEL not in {lbl["name"] if isinstance(lbl, dict) else lbl for lbl in i.get("labels", [])}:
            continue
        out.append({"number": i["number"], "url": i["html_url"], "state": i["state"], "title": i["title"],
                    "fields": parse_body(i.get("body") or "")})
    return sorted(out, key=lambda e: ((e["fields"] or {}).get("id", ""), e["number"]))


def fetch(repo: str = REPO) -> list[dict]:
    issues, page = [], 1
    while True:
        res = subprocess.run(["gh", "api", f"repos/{repo}/issues?state=all&labels={LABEL}&per_page=100&page={page}"],
                             capture_output=True, text=True, check=True)
        batch = json.loads(res.stdout)
        issues += batch
        if len(batch) < 100:
            return normalize(issues)
        page += 1


def render_index(snapshot: list[dict]) -> str:
    lines = ["# Issue log", "",
             "Generated by `tools/issue_log.py --fetch` from the GitHub Issues of this repository labelled "
             f"`{LABEL}` (FSD 1.0 FU-13; OPS-011). Do not edit by hand: change the issue on GitHub, then regenerate. "
             "Synthetic or anonymized evidence only; private operational or client data stays in the operations "
             "project.", "",
             f"Statuses: {', '.join(STATUSES)}. Severities: {', '.join(SEVERITIES)}.", "",
             "| Id | GitHub | Status | Severity | Component | Affected | Target | Detected | Summary |",
             "|---|---|---|---|---|---|---|---|---|"]
    for e in snapshot:
        f = e["fields"] or {}
        summary = TITLE_ID.sub("", e["title"])
        lines.append(f"| {f.get('id', '')} | [#{e['number']}]({e['url']}) ({e['state']}) | {f.get('status', '')} | "
                     f"{f.get('severity', '')} | {_cell(f.get('component', ''))} | {_cell(f.get('affected_release', ''))} | "
                     f"{_cell(f.get('target_release', ''))} | {f.get('detected', '')} | {_cell(summary)} |")
    for e in snapshot:
        f = e["fields"] or {}
        summary = TITLE_ID.sub("", e["title"])
        lines += ["", f"## {f.get('id', '?')}: {_cell(summary)}", "", "| Field | Value |", "|---|---|"]
        lines += [f"| {label} | {_cell(f.get(key, ''))} |" for key, label in FIELDS if key != "id"]
    return "\n".join(lines) + "\n"


def private_findings(text: str, where: str) -> list[str]:
    return [f"{where}: holds {what}" for what, pat in PRIVATE if pat.search(text)]


def check(snapshot: list[dict], index_text: str | None) -> list[str]:
    errs = []
    seen = []
    for e in snapshot:
        f = e.get("fields")
        where = f"#{e.get('number')}"
        if not f:
            errs.append(f"{where}: the body has no {MARK} field table")
            continue
        iid = f.get("id", "")
        where = f"{iid or where} (#{e.get('number')})"
        if not ISSUE_ID.match(iid):
            errs.append(f"{where}: Issue-ID must look like ISSUE-0001")
        if not e.get("title", "").startswith(f"{iid}: "):
            errs.append(f"{where}: the title must start with '{iid}: '")
        seen.append(iid)
        for key, label in FIELDS:
            if key not in f or f[key].strip().lower() in NONE_WORDS:
                errs.append(f"{where}: field '{label}' is missing or empty")
        if f.get("detected") and not DATE.match(f["detected"]):
            errs.append(f"{where}: Detected must be a date YYYY-MM-DD")
        status = f.get("status", "")
        if status not in STATUSES:
            errs.append(f"{where}: Status must be one of {', '.join(STATUSES)}")
        if f.get("severity") not in SEVERITIES:
            errs.append(f"{where}: Severity must be one of {', '.join(SEVERITIES)}")
        if (e.get("state") == "closed") != (status in CLOSED_STATUSES):
            errs.append(f"{where}: GitHub state {e.get('state')} does not match status {status}")
        if status in NEEDS_FIX and f.get("fix", "").strip().lower() in NONE_WORDS | {"none"}:
            errs.append(f"{where}: a {status} issue needs its fix and pull request"
                        + (" (for WONT_FIX: the decision)" if status == "WONT_FIX" else ""))
        if status in NEEDS_REGRESSION and f.get("test_evidence", "").strip().lower() in NONE_WORDS | {"none"}:
            errs.append(f"{where}: a {status} issue needs regression evidence")
        errs += private_findings(json.dumps(e, ensure_ascii=False), where)
    dupes = sorted({i for i in seen if seen.count(i) > 1})
    if dupes:
        errs.append(f"duplicate issue ids: {', '.join(dupes)}")
    numbered = sorted(i for i in set(seen) if ISSUE_ID.match(i))
    if numbered != [f"ISSUE-{n:04d}" for n in range(1, len(numbered) + 1)]:
        errs.append("issue ids must run from ISSUE-0001 without a gap")
    if index_text is not None:
        if index_text != render_index(snapshot):
            errs.append(f"{INDEX} differs from the index generated from {SNAPSHOT} (run tools/issue_log.py --fetch)")
        errs += private_findings(index_text, str(INDEX))
    return errs


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--fetch", action="store_true", help="refresh the snapshot from GitHub and regenerate the index")
    ap.add_argument("--body", metavar="FIELDS_JSON", help="print the issue body for the fields in this JSON file")
    a = ap.parse_args(argv)
    if a.body:
        sys.stdout.write(body(json.loads(Path(a.body).read_text(encoding="utf-8"))))
        return 0
    if a.fetch:
        snap = fetch()
        (ROOT / SNAPSHOT).write_text(json.dumps(snap, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
        (ROOT / INDEX).write_text(render_index(snap), encoding="utf-8")
        print(f"wrote {SNAPSHOT} and {INDEX}: {len(snap)} issue(s)")
    snap = json.loads((ROOT / SNAPSHOT).read_text(encoding="utf-8"))
    errs = check(snap, (ROOT / INDEX).read_text(encoding="utf-8"))
    for e in errs:
        print(f"ISSUE_LOG: {e}")
    print("ISSUE_LOG " + ("FAIL" if errs else "PASS") + f" ({len(snap)} issue(s))")
    return 1 if errs else 0


if __name__ == "__main__":
    sys.exit(main())
