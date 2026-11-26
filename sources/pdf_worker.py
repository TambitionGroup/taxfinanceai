"""Isolated PDF text extraction worker (S02R-03). Run by sources.extract as
``python -I pdf_worker.py MAX_CHARS MAX_PAGES MEMORY_MB CPU_SECONDS`` with the PDF on stdin
and a minimal environment (no database, secret or Django variables).

Standalone on purpose: it imports only pypdf, so a hostile PDF is parsed in a process that
holds no application state or credentials, under address-space and CPU limits, with pypdf's
decompression limits lowered to a fraction of the memory budget. Text is accumulated page by
page against the character budget; exceeding any budget is a failure, never a truncation.
Writes one JSON object to stdout: {"ok": bool, "text": str, "reason": str}.
"""
import io
import json
import resource
import sys


def emit(ok, text="", reason=""):
    sys.stdout.write(json.dumps({"ok": ok, "text": text, "reason": reason}))
    sys.stdout.flush()
    sys.exit(0)


def main():
    max_chars, max_pages, memory_mb, cpu_seconds = (int(a) for a in sys.argv[1:5])
    data = sys.stdin.buffer.read()
    import pypdf  # trusted import before the limits apply
    from pypdf.errors import LimitReachedError

    cap = max(1_000_000, memory_mb * 1024 * 1024 // 4)
    pypdf.overwrite_configuration(
        zlib_maximum_output_length=cap, lzw_maximum_output_length=cap, run_length_maximum_output_length=cap,
        jbig2_maximum_output_length=cap, maximum_declared_stream_length=cap,
        array_based_stream_maximum_output_length=cap)
    resource.setrlimit(resource.RLIMIT_AS, (memory_mb * 1024 * 1024, memory_mb * 1024 * 1024))
    resource.setrlimit(resource.RLIMIT_CPU, (cpu_seconds, cpu_seconds))
    try:
        reader = pypdf.PdfReader(io.BytesIO(data), strict=False)
        if reader.is_encrypted:
            emit(False, reason="encrypted PDF")
        if len(reader.pages) > max_pages:
            emit(False, reason="too many pages")
        parts, total = [], 0
        for page in reader.pages:
            text = page.extract_text() or ""
            total += len(text) + 1
            if total > max_chars:
                emit(False, reason="text exceeds extraction budget")
            parts.append(text)
        text = "\n".join(parts)
        if not text.strip():
            emit(False, reason="no text layer")
        emit(True, text=text)
    except MemoryError:
        emit(False, reason="extraction resource budget exceeded (memory)")
    except LimitReachedError:
        emit(False, reason="extraction resource budget exceeded (decompression limit)")
    except Exception as exc:  # untrusted input: any parser failure is EXTRACTION_FAILED
        emit(False, reason=f"unreadable PDF ({exc.__class__.__name__})")


if __name__ == "__main__":
    main()
