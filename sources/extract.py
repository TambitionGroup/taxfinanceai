"""FC-02.01 processing by content type (sniffed from bytes, never from the client's header).

CSV and plain text: EXTRACTED (CSV is parsed only by an explicit import, FC-03.02/04.02).
PDF with a text layer: evidence-only text EXTRACTED (pypdf, Owner decision 2026-11-26).
Anything else (ZIP, binary, encrypted or text-less PDF, oversized PDF): EXTRACTION_FAILED.

S02R-03: extraction is complete or it fails. Text longer than the character budget, a PDF
whose parsing exceeds the memory/decompression or time budget, and any parser failure are
EXTRACTION_FAILED (the original is kept; the upload raises UNSUPPORTED_FORMAT with the
reason). PDFs are parsed in an isolated worker process (sources/pdf_worker.py).
"""
import json
import math
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

import pypdf

PDF_MAX_PAGES = 500
EXTRACTOR = f"pypdf-{pypdf.__version__}"
WORKER = Path(__file__).resolve().with_name("pdf_worker.py")
OUTPUT_SLACK = 64 * 1024  # JSON framing around the text


@dataclass(frozen=True)
class Extraction:
    media_type: str
    ok: bool
    text: str = ""
    extractor: str = ""
    reason: str = ""


@dataclass(frozen=True)
class Budget:
    max_chars: int
    timeout_seconds: float
    memory_mb: int


def worker_env():
    """The PDF worker gets no application environment (database, secrets, Django settings)."""
    return {"PATH": "/usr/bin:/bin", "LANG": "C.UTF-8"}


def _as_text(data):
    if b"\x00" in data:
        return None
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        return None
    printable = sum(ch.isprintable() or ch in "\r\n\t" for ch in text)
    return text if text and printable / len(text) >= 0.95 else None


def _pdf(data, budget):
    cpu = max(1, math.ceil(budget.timeout_seconds) + 1)
    try:
        res = subprocess.run([sys.executable, "-I", str(WORKER), str(budget.max_chars), str(PDF_MAX_PAGES),
                              str(budget.memory_mb), str(cpu)],
                             input=data, capture_output=True, timeout=budget.timeout_seconds, env=worker_env(),
                             check=False)
    except subprocess.TimeoutExpired:
        return Extraction("application/pdf", False, reason="extraction time budget exceeded")
    if res.returncode != 0:
        why = "resource budget exceeded" if res.returncode < 0 or b"MemoryError" in res.stderr else "worker error"
        return Extraction("application/pdf", False, reason=f"extraction {why}")
    if len(res.stdout) > budget.max_chars * 6 + OUTPUT_SLACK:  # JSON escaping at most ~6 bytes per char
        return Extraction("application/pdf", False, reason="text exceeds extraction budget")
    try:
        out = json.loads(res.stdout)
    except ValueError:
        return Extraction("application/pdf", False, reason="extraction worker error")
    if not out.get("ok"):
        return Extraction("application/pdf", False, reason=str(out.get("reason", "unreadable PDF"))[:200])
    text = out.get("text", "")
    if len(text) > budget.max_chars:
        return Extraction("application/pdf", False, reason="text exceeds extraction budget")
    return Extraction("application/pdf", True, text=text, extractor=EXTRACTOR)


def extract(filename, data, budget):
    name = (filename or "").lower()
    if data.startswith(b"%PDF-"):
        return _pdf(data, budget)
    if data.startswith((b"PK\x03\x04", b"PK\x05\x06", b"\x1f\x8b", b"7z\xbc\xaf", b"Rar!")):
        return Extraction("application/zip" if data.startswith(b"PK") else "application/octet-stream", False,
                          reason="archive")
    text = _as_text(data)
    if text is None:
        return Extraction("application/octet-stream", False, reason="binary or undecodable")
    media = "text/csv" if name.endswith(".csv") else "text/plain"
    if len(text) > budget.max_chars:
        return Extraction(media, False, reason="text exceeds extraction budget")
    return Extraction(media, True, text=text, extractor="utf-8")
