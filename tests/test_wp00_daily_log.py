"""WP-00 Daily Log rule and template (FSD 1.0 FU-26; OPS-013; scenario AT-067). The Daily Log itself is a Google
Doc in the Owner's Drive: the repository holds only the rule and an empty template, never the Log, its link or its
Drive file identifier. The status view is tested with the Worker (worker/test/worker.test.mjs, OPS-013)."""
import re
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
TEMPLATE = ROOT / "governance" / "templates" / "TFAI_Daily_Log_Entry_Template.md"
SECTIONS = ["Operating events", "Current status", "Open items", "Unfinished work", "Planned items"]
# a Google Docs, Sheets or Drive file link with an identifier; a synthetic identifier repeats one character
DRIVE_ID = re.compile(r"(?:docs|drive)\.google\.com/(?:document|spreadsheets|presentation|file)/d/([A-Za-z0-9_-]{20,})")


@pytest.mark.req("OPS-013")
def test_the_repository_holds_the_rule_and_an_empty_five_section_template():
    text = TEMPLATE.read_text(encoding="utf-8")
    assert re.findall(r"^### (.+)$", text, re.M) == SECTIONS
    entry = text.split("\n---\n", 1)[1]
    for body in re.split(r"^### .+$", entry, flags=re.M)[1:]:
        assert re.sub(r"<!--.*?-->", "", body, flags=re.S).strip() == ""  # every section is empty
    assert "TaxFinanceAI/00-Operations" in text and "TaxFinanceAI Daily Log" in text
    assert not DRIVE_ID.search(text) and "http" not in text
    rule = (ROOT / "CLAUDE.md").read_text(encoding="utf-8")
    assert "Read the Daily Log" in rule and "at the start of a session and append to it at the end" in rule
    assert "never copy it into Git" in rule


@pytest.mark.req("OPS-013")
def test_no_tracked_file_carries_a_google_document_identifier():
    """OPS-013 negative (3), for the tree at HEAD and the working tree: no Drive file identifier of the Log (or of
    any other Google file) is in the repository. The scan of the complete reachable history is a handoff step."""
    files = subprocess.run(["git", "ls-files", "-z"], cwd=ROOT, capture_output=True, check=True).stdout.split(b"\0")
    found = []
    for name in filter(None, files):
        path = ROOT / name.decode()
        if not path.is_file():
            continue
        for m in DRIVE_ID.finditer(path.read_bytes().decode("utf-8", "replace")):
            if len(set(m.group(1))) > 1:  # a synthetic identifier is one repeated character
                found.append(f"{name.decode()}: {m.group(0)[:40]}...")
    assert found == []
