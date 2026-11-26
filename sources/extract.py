"""FC-02.01 processing by content type (sniffed from bytes, never from the client's header).

CSV and plain text: EXTRACTED (CSV is parsed only by an explicit import, FC-03.02/04.02).
PDF with a text layer: evidence-only text EXTRACTED (pypdf, Owner decision 2026-11-26).
Anything else (ZIP, binary, encrypted or text-less PDF, oversized PDF): EXTRACTION_FAILED.
"""
import io
from dataclasses import dataclass

import pypdf

PDF_MAX_PAGES = 500
TEXT_MAX_CHARS = 2_000_000
EXTRACTOR = f"pypdf-{pypdf.__version__}"


@dataclass(frozen=True)
class Extraction:
    media_type: str
    ok: bool
    text: str = ""
    extractor: str = ""
    reason: str = ""


def _as_text(data):
    if b"\x00" in data:
        return None
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        return None
    printable = sum(ch.isprintable() or ch in "\r\n\t" for ch in text)
    return text if text and printable / len(text) >= 0.95 else None


def extract(filename, data):
    name = (filename or "").lower()
    if data.startswith(b"%PDF-"):
        try:
            reader = pypdf.PdfReader(io.BytesIO(data), strict=False)
            if reader.is_encrypted:
                return Extraction("application/pdf", False, reason="encrypted PDF")
            if len(reader.pages) > PDF_MAX_PAGES:
                return Extraction("application/pdf", False, reason="too many pages")
            text = "\n".join((page.extract_text() or "") for page in reader.pages)[:TEXT_MAX_CHARS]
        except Exception as exc:  # untrusted input: any parser failure is EXTRACTION_FAILED
            return Extraction("application/pdf", False, reason=f"unreadable PDF ({exc.__class__.__name__})")
        if not text.strip():
            return Extraction("application/pdf", False, reason="no text layer")
        return Extraction("application/pdf", True, text=text, extractor=EXTRACTOR)
    if data.startswith((b"PK\x03\x04", b"PK\x05\x06", b"\x1f\x8b", b"7z\xbc\xaf", b"Rar!")):
        return Extraction("application/zip" if data.startswith(b"PK") else "application/octet-stream", False,
                          reason="archive")
    text = _as_text(data)
    if text is None:
        return Extraction("application/octet-stream", False, reason="binary or undecodable")
    media = "text/csv" if name.endswith(".csv") else "text/plain"
    return Extraction(media, True, text=text[:TEXT_MAX_CHARS], extractor="utf-8")
