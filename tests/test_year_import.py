"""TFAI-DEC-NEXT-003, step 4 of the next version, K3: the import of a whole year and the reports of Wave (banking 0055; TFAI-NVR-002 R-069 to R-072,
R-075, R-169, R-170; criteria 8.1 to 8.20). A report with text is read by a fixed program and used when its six checks pass; a picture that an AI read
waits for one confirmation of the whole. The reading of a PDF itself is tested with the agent (worker/test/k4_reader.test.mjs): here its output comes in
as the agent hands it over. The layouts are those of the design, made up here; every expected amount is worked out by hand. Synthetic data only."""
import csv
import hashlib
import io
import json
import re
from datetime import datetime, timezone
from pathlib import Path

import psycopg
import pytest

from .h2 import MY_DRIVE, fid
from .test_rel_r1_pdf import table
from .test_wp02_intake import CSV, PDF, ag, bind, binding_of, company, files, ok, request_root, report_root
from .test_wp03_dependency import val
from .test_wp03_formats import mine, work
from .test_wp12_desk import make
from .test_wp14_payroll import clock, do, drop, home, host, no
from .test_wp14_payroll import read as read_csv
from .test_wui_folders import _functions, _head

NOW = datetime(2026, 12, 18, 15, 0, 0, tzinfo=timezone.utc)
WAVE = "2025/28-Ledger-Report"
FIRST, SECOND = ("2025", "2025-06-10", "2026-05-31"), ("2026", "2026-06-01", "2027-05-31")
CASH, HST, SHARES, SALES, OFFICE = "Operating Account", "HST Payable", "Common Shares", "Consulting Income", "Office Supplies"
HEAD = ["Date", "Description", "Debit", "Credit", "Balance"]
# name, starting balance, rows (date, text, debit, credit, running balance), totals (debit, credit, ending balance), balance change
LEDGER = [
    (CASH, "0.00", [("2025-06-12", "Shares issued", "5,000.00", "", "5,000.00"), ("2025-07-15", "Acme Industrial INV-7", "1,130.00", "", "6,130.00"),
                    ("2025-08-20", "Maple Computers", "", "226.00", "5,904.00"), ("2026-03-02", "Monthly fee", "", "12.50", "5,891.50")], ("6,130.00", "238.50", "5,891.50"), "5,891.50"),
    (HST, "0.00", [("2025-07-15", "Acme Industrial INV-7", "", "130.00", "130.00"), ("2025-08-20", "Maple Computers", "26.00", "", "104.00")], ("26.00", "130.00", "104.00"), "104.00"),
    (SHARES, "0.00", [("2025-06-12", "Shares issued", "", "5,000.00", "5,000.00")], ("0.00", "5,000.00", "5,000.00"), "5,000.00"),
    (SALES, "0.00", [("2025-07-15", "Acme Industrial INV-7", "", "1,000.00", "1,000.00")], ("0.00", "1,000.00", "1,000.00"), "1,000.00"),
    (OFFICE, "0.00", [("2025-08-20", "Maple Computers", "200.00", "", "200.00"), ("2026-03-02", "Monthly fee", "12.50", "", "212.50")], ("212.50", "0.00", "212.50"), "212.50"),
]
TRIAL = [(CASH, "5,891.50", ""), (HST, "", "104.00"), (SHARES, "", "5,000.00"), (SALES, "", "1,000.00"), (OFFICE, "212.50", "")]


# ---------------------------------------------------------------- the reports as they are printed
def ledger(name, accounts=None, start="Jun 10, 2025", end="May 31, 2026", basis="Accrual"):
    out = [["Account Transactions"], [name], [f"Date Range: {start} to {end}"], [f"Report Type: {basis}"], HEAD]
    for title, opening, rows, total, change in accounts or LEDGER:
        out += [[title], ["", "Starting Balance", "", "", opening], *map(list, rows), ["", "Totals and Ending Balance", *total], ["", "Balance Change", "", "", change]]
    return out


def trial(name, rows=None, day="May 31, 2026", total=("6,104.00", "6,104.00")):
    return [["Trial Balance"], [name], [f"As of {day}"], ["Accounts", "Debit", "Credit"], *map(list, rows or TRIAL), ["Total", *total]]


def text(cells):
    f = io.StringIO()
    csv.writer(f, lineterminator="").writerow(cells)
    return f.getvalue()


def sheet(lines):
    return "\n".join(text(c) for c in lines) + "\n"


def dated(cells):
    return len(cells) == 5 and (cells[0][:4].isdigit() or re.fullmatch("[A-Z][a-z]{2} [0-9]{2}, [0-9]{4}", cells[0]) is not None)


def pages(lines, size=12):
    """The lines on printed pages, the head of the table again on each: a list of pages."""
    at = lines.index(HEAD) + 1 if HEAD in lines else 0
    parts = [lines[at + i:at + i + size] for i in range(0, len(lines) - at, size)]
    return [(lines[:at] if n == 0 else [HEAD] if at else []) + p + [[f"Page {n + 1} of {len(parts)}"]] for n, p in enumerate(parts)]


def printed(parts):
    """What the reader of the agent writes down of a PDF with these pages (agent/k4/reader.js, PDF@1): below a heading with a debit and a credit
    every line has the cells of that heading."""
    out, width = [f"#TFAI-PDF@1,{len(parts)}"], 0
    for n, p in enumerate(parts, 1):
        out.append(f"#PAGE,{n},{len(p)},{sum(map(dated, p))}")
        for c in p:
            width = len(c) if "Debit" in c and "Credit" in c else width
            out.append(f"{n},{text(c + [''] * (width - len(c)))}")
    return "\n".join(out) + "\n"


def test_the_pages_written_down_here_are_those_that_the_reader_of_the_agent_writes_down():
    """worker/test/k4_reader.test.mjs makes a PDF of the same pages and expects the same text of the reader."""
    held = json.loads((Path(__file__).resolve().parents[1] / "worker" / "test" / "k4_reader_pages.json").read_text(encoding="utf-8"))
    assert held["pages"] == pages(ledger("CO-W1 Synthetic")) and held["text"] == printed(held["pages"])


# ---------------------------------------------------------------- the world
@pytest.fixture(scope="module")
def yw(tmp_path_factory, bootstrapped):
    w = make(tmp_path_factory.mktemp("year-import"), "yimp")
    clock(w, NOW)
    yield w


def firm(w, label, *spans):
    """A company of its own for each case, with its fiscal years; a year keeps the books of the outside ledger until somebody says otherwise."""
    co = w["cos"][label] = company(w["inst"], label)
    co["home"], co["legal"] = fid(f"home{label}"), f"CO-{label} Synthetic"
    home(w, co)
    with psycopg.connect(w["inst"].super_url(), autocommit=False) as c:
        c.execute("SET LOCAL session_replication_role = replica")
        for name, a, b in spans or (FIRST, SECOND):
            pid = c.execute("INSERT INTO tfai_fiscal_period (company_id, label, start_date, end_date, kind, status, reason, settings_version_no, year_name) "
                            "VALUES (%s, %s, %s, %s, 'SHORT', 'OPEN', 'FIRST_YEAR', 1, %s) RETURNING id", [co["cid"], "FY" + b, a, b, name]).fetchone()[0]
            c.execute("INSERT INTO tfai_book (company_id, period_id, source, set_at) VALUES (%s, %s, 'WAVE', now())", [co["cid"], pid])
            co[name] = str(pid)
    return co


def bring(w, co, name, content, folder=WAVE):
    """A PDF of the Inbox whose text the agent read. content: its printed pages, or why there is no text."""
    data = f"%PDF-1.4 synthetic {name}".encode()
    sid, c = drop(w, co, data, name, folder, media=PDF)
    body = {"company_id": co["cid"], "source_id": sid, "copy_file_id": c["file_id"], "copy_revision": c["m1"]["head_revision"], "sha256": hashlib.sha256(data).hexdigest(), "parser_version": "PDF@1"}
    body |= {"no_text": content, "pages": 2} if isinstance(content, str) else {"text": printed(content), "pages": len(content)}
    out = ok(ag(w, "agent_parse_source", body, company=co["cid"], when=w["now"]))
    assert out["outcome"] == ("NO_TEXT" if isinstance(content, str) else "EXTRACTED"), out
    return sid, c


def seen(w, co, year=2025, **p):
    return do(w, co, "year_import_list", fiscal_year=year, **p)


def report(w, co, sid, year=2025):
    return next(r for r in seen(w, co, year)["reports"] if r["source_id"] == sid)


def results(r):
    return {c["no"]: c["result"] for c in r["checks"]}


def failed(r):
    """{check: [(rule, page, account, row)]} of the checks that did not pass."""
    return {c["no"]: [(f["rule"], f.get("page"), f.get("account"), f.get("row")) for f in c["found"]] for c in r["checks"] if c["result"] == "FAIL"}


def balance(w, co, year="2025"):
    """Per account of the year: opening and movement in cents, debit less credit."""
    return {a: (o, m) for a, o, m in w["inst"].sql("SELECT account, opening, moved FROM tfai_book_balance(%s, %s)", [co["cid"], co[year]])}


def points(w, co, year="2025"):
    """What the reconciliation of the year still waits for."""
    return w["inst"].sql("SELECT tfai_rec_open(%s, f) FROM tfai_fiscal_period f WHERE f.id = %s", [co["cid"], co[year]])[0][0]


def waits(w, co):
    return {p["code"]: p["count"] for p in points(w, co) if p["code"] in ("REPORT_STOPPED", "EARLY_ROWS")}


def ledger_step(w, co, year=2025):
    """The step "Ledger" of the work of the year: is it done, and the reports a check stopped."""
    k = next(s for s in do(w, co, "ai_steps", fiscal_year=year)["steps"] if s["code"] == "LEDGER")
    assert k["work"].get("STOPPED", 0) == len([x for x in k["items"] if x["what"] == "STOPPED"]), k
    return k["state"] == "DONE", [x["name"] for x in k["items"] if x["what"] == "STOPPED"]


ALL_PASS = {1: "PASS", 2: "PASS", 3: "PASS", 4: "PASS", 5: "PASS"}
MOVED = {CASH: 589150, HST: -10400, SHARES: -500000, SALES: -100000, OFFICE: 21250}


# ---------------------------------------------------------------- 1. a report with text
def test_a_report_with_text_is_used_without_a_confirmation_and_says_when_a_second_report_is_missing(yw):
    """8.2, 8.17, 8.20: no AI takes part, no person is asked, and the remark stands in three places until the trial balance is there."""
    inst, co = yw["inst"], firm(yw, "W1")
    data = b"%PDF-1.4 synthetic general ledger"
    sid, c = drop(yw, co, data, "general ledger.pdf", WAVE, media=PDF)
    item, = mine(work(yw), sid)
    assert (item["action"], item["copy_file_id"]) == ("READ", c["file_id"])
    body = {"company_id": co["cid"], "source_id": sid, "copy_file_id": c["file_id"], "copy_revision": c["m1"]["head_revision"], "parser_version": "PDF@1", "text": printed(pages(ledger(co["legal"]))), "pages": 3}
    # the text belongs to the bytes that were read, not to another file
    assert ag(yw, "agent_parse_source", {**body, "sha256": "0" * 64}, company=co["cid"], when=yw["now"])["code"] == "E-PARSER-BYTES"
    assert ok(ag(yw, "agent_parse_source", {**body, "sha256": hashlib.sha256(data).hexdigest()}, company=co["cid"], when=yw["now"]))["outcome"] == "EXTRACTED"
    assert mine(work(yw), sid) == []
    r = report(yw, co, sid)
    assert (r["kind"], r["state"], r["medium"], r["rows"], r["pages"], r["from"], r["to"], r["basis"]) == ("GL_DETAIL", "USED", "PDF", 10, 3, "2025-06-10", "2026-05-31", "ACCRUAL")
    assert results(r) == ALL_PASS and r["second"] == {"state": "NONE"} and "confirmed_at" not in r
    assert balance(yw, co) == {a: (0, m) for a, m in MOVED.items()}
    assert inst.sql("SELECT count(*) FROM tfai_extraction_record WHERE company_id = %s", [co["cid"]]) == [(0,)]
    paper = lambda: json.dumps(inst.sql("SELECT tfai_report_trial_balance(%s, 2025, f) FROM tfai_fiscal_period f WHERE f.id = %s", [co["cid"], co["2025"]])[0][0])  # noqa: E731
    gaps = lambda: {g["code"] for g in inst.sql("SELECT gaps FROM tfai_fiscal_period f CROSS JOIN LATERAL tfai_check_ledger(%s, %s, f) q WHERE f.id = %s", [co["cid"], co["owner"]["id"], co["2025"]])[0][0]}  # noqa: E731
    assert "Checked without a second report: general ledger.pdf" in paper() and "Debits equal credits." in paper()
    assert "NO_SECOND_REPORT" in gaps() and "LEDGER_FILE_NOT_IMPORTED" not in gaps()
    # the trial balance of the last day: the sixth check, and the remark is gone everywhere
    tid, _ = bring(yw, co, "trial balance.pdf", pages(trial(co["legal"])))
    assert (report(yw, co, tid)["state"], results(report(yw, co, tid))) == ("USED", {1: "PASS", 2: "PASS", 3: "NONE", 4: "NONE", 5: "PASS"})
    s = report(yw, co, sid)["second"]
    assert (s["state"], s["day"], s["accounts"], s["absent"]) == ("SAME", "2026-05-31", [], [])
    assert "NO_SECOND_REPORT" not in gaps() and "Checked without a second report" not in paper()
    # the lines can be opened one by one
    assert seen(yw, co, report_id=report(yw, co, tid)["report_id"])["report"]["kind"] == "TRIAL_BALANCE"


def put(lines, row, col, value):
    """The printed lines with one cell changed; row: the text of the line and its account."""
    out, account = [list(c) for c in lines], None
    for c in out:
        account = c[0] if len(c) == 1 else account
        if (account, c[0]) == row:
            c[col] = value
            return out
    raise AssertionError(row)


def without(lines, row):
    account = None
    for n, c in enumerate(lines):
        account = c[0] if len(c) == 1 else account
        if (account, c[0]) == row:
            return lines[:n] + lines[n + 1:]
    raise AssertionError(row)


def judged(w, co, parts):
    """The checks 1 to 5 of pages as the program reads them, without taking the report in."""
    return w["inst"].sql("SELECT tfai_wave_check(%s, 'PDF', f, '2026-12-18', tfai_wave_read(%s, 'CAD')) FROM tfai_fiscal_period f WHERE f.id = %s", [co["cid"], printed(parts), co["2025"]])[0][0]


def test_a_changed_digit_a_missing_row_and_a_missing_page_are_named_with_their_place(yw):
    """8.3, 8.4, 8.15, 8.16: what is wrong, on which page, in which account and row."""
    co = firm(yw, "W2")
    good = ledger(co["legal"])
    assert failed(judged(yw, co, pages(good))) == {}
    # one digit of the Maple invoice: 228.00 in place of 226.00. Its running balance does not follow, the account and the day do not add up
    bad = judged(yw, co, pages(put(good, (CASH, "2025-08-20"), 3, "228.00")))
    f = failed(bad)
    # page 1 has five lines above the first account: its heading, its starting balance and the third row stand in the lines 6, 7 and 10
    assert f[3] == [("BALANCE", 1, CASH, 10)] and ("ACCOUNT_TOTAL", 1, CASH, None) in f[4] and ("DAY", None, None, None) in f[4] and [x[0] for x in f[5]] == ["WHOLE"]
    day = next(x for c in bad["checks"] if c["no"] == 4 for x in c["found"] if x["rule"] == "DAY")
    assert (day["day"], day["expected"], day["found"]) == ("2025-08-20", 22600, 22800)
    # a row that is missing: the row after it, or the end of its account when it was the last one
    f = failed(judged(yw, co, pages(without(good, (CASH, "2025-07-15")))))
    assert f[2] == [("ROW_MISSING_OR_CHANGED", 1, CASH, 9)]
    f = failed(judged(yw, co, pages(without(good, (OFFICE, "2026-03-02")))))
    assert [x[:3] for x in f[2]] == [("ROW_MISSING_OR_CHANGED", 3, OFFICE)]
    # a page that is missing
    whole = pages(good)
    f = failed(judged(yw, co, [whole[0], whole[2]]))
    assert ("PAGES", None, None, None) in f[2] and 5 in f
    # two amounts exchanged between two rows of one account: the day tells it, though the account adds up
    swapped = put(put(good, (CASH, "2025-08-20"), 3, "12.50"), (CASH, "2026-03-02"), 3, "226.00")
    f = failed(judged(yw, co, pages(swapped)))
    assert f[3][0] == ("BALANCE", 1, CASH, 10) and [x[0] for x in f[4]] == ["DAY", "DAY"] and 5 not in f
    # the wrong report: another company, another year, by payment
    assert [x[0] for x in failed(judged(yw, co, pages(ledger("Somebody Else Synthetic"))))[1]] == ["COMPANY"]
    assert [x[0] for x in failed(judged(yw, co, pages(ledger(co["legal"], start="Jun 1, 2024", end="May 31, 2025"))))[1]] == ["PERIOD"]
    assert [x[0] for x in failed(judged(yw, co, pages(ledger(co["legal"], basis="Cash Basis (Paid)"))))[1]] == ["BASIS"]
    # a character that the PDF does not explain stops the reading at its line; it is not guessed
    f = failed(judged(yw, co, pages(put(good, (CASH, "2025-07-15"), 2, "1,13\ufffd.00"))))
    assert f == {2: [("UNREADABLE", 1, None, 9)]} or f == {2: [("UNREADABLE", 1, CASH, 9)]}


def test_a_report_that_fails_a_check_is_not_used_and_the_same_content_is_taken_once(yw):
    """8.3, 8.5, 8.18, 12.29: nothing of a stopped report counts; the CSV gives the same balances as the PDF, and afterwards nothing is taken twice."""
    co = firm(yw, "W3")
    sid, _ = bring(yw, co, "damaged.pdf", pages(put(ledger(co["legal"]), (CASH, "2025-08-20"), 3, "228.00")))
    assert report(yw, co, sid)["state"] == "STOPPED" and balance(yw, co) == {}
    assert yw["inst"].sql("SELECT count(*) FROM tfai_ledger_report WHERE company_id = %s", [co["cid"]]) == [(0,)]
    assert ledger_step(yw, co) == (False, ["damaged.pdf"])  # a stopped report is no finished work (R-247)
    gl = read_csv(yw, co, sheet(ledger(co["legal"])).encode(), "account transactions.csv", WAVE)
    assert (report(yw, co, gl)["state"], report(yw, co, gl)["medium"], results(report(yw, co, gl))) == ("USED", "CSV", ALL_PASS)
    assert balance(yw, co) == {a: (0, m) for a, m in MOVED.items()}
    assert ledger_step(yw, co) == (True, [])  # a good report of the same kind and days took its place
    again, _ = bring(yw, co, "general ledger.pdf", pages(ledger(co["legal"])))
    r = report(yw, co, again)
    assert (r["state"], r["ledger_report_id"]) == ("SAME", report(yw, co, gl)["ledger_report_id"])
    assert balance(yw, co) == {a: (0, m) for a, m in MOVED.items()}


# ---------------------------------------------------------------- 2. days outside the year
def test_rows_after_the_year_are_kept_for_the_next_one(yw):
    """8.6"""
    co = firm(yw, "W4")
    more = [list(a) for a in LEDGER]
    more[0] = [CASH, "0.00", LEDGER[0][2] + [("2026-07-03", "Acme Industrial INV-8", "565.00", "", "6,456.50")], ("6,695.00", "238.50", "6,456.50"), "6,456.50"]
    more[1] = [HST, "0.00", LEDGER[1][2] + [("2026-07-03", "Acme Industrial INV-8", "", "65.00", "169.00")], ("26.00", "195.00", "169.00"), "169.00"]
    more[3] = [SALES, "0.00", LEDGER[3][2] + [("2026-07-03", "Acme Industrial INV-8", "", "500.00", "1,500.00")], ("0.00", "1,500.00", "1,500.00"), "1,500.00"]
    sid, _ = bring(yw, co, "general ledger.pdf", pages(ledger(co["legal"], more, end="Aug 31, 2026")))
    assert report(yw, co, sid)["state"] == "USED"
    assert balance(yw, co) == {a: (0, m) for a, m in MOVED.items()}
    assert {a: m for a, (_, m) in balance(yw, co, "2026").items() if m} == {CASH: 56500, HST: -6500, SALES: -50000}
    # the trial balance of the last day of the year is compared with that day, not with the end of the report
    bring(yw, co, "trial balance.pdf", pages(trial(co["legal"])))
    assert report(yw, co, sid)["second"]["state"] == "SAME"


def test_rows_before_the_first_year_are_asked_once_and_the_answer_decides(yw):
    """8.7"""
    co = firm(yw, "W5")
    more = [list(a) for a in LEDGER]
    more[0] = [CASH, "0.00", [("2025-05-20", "Shares issued", "100.00", "", "100.00")] + [(d, t, a, b, v) for (d, t, a, b, _), v in zip(LEDGER[0][2], ("5,100.00", "6,230.00", "6,004.00", "5,991.50"))],
               ("6,230.00", "238.50", "5,991.50"), "5,991.50"]
    more[2] = [SHARES, "0.00", [("2025-05-20", "Shares issued", "", "100.00", "100.00"), ("2025-06-12", "Shares issued", "", "5,000.00", "5,100.00")], ("0.00", "5,100.00", "5,100.00"), "5,100.00"]
    sid, _ = bring(yw, co, "general ledger.pdf", pages(ledger(co["legal"], more, start="May 1, 2025")))
    assert report(yw, co, sid)["state"] == "USED"
    early = seen(yw, co)["early"]
    assert [(e["day"], e["account"], e.get("debit"), e.get("credit"), e.get("answer")) for e in early] == [("2025-05-20", CASH, 10000, 0, None), ("2025-05-20", SHARES, 0, 10000, None)]
    # the page of every year says that they wait, and where they are answered
    assert seen(yw, co, 2026)["early"] == []
    assert [seen(yw, co, y)["early_open"] for y in (2025, 2026)] == [{"rows": 2, "fiscal_year": 2025, "period_end": "2026-05-31"}] * 2
    assert next(p for p in points(yw, co) if p["code"] == "EARLY_ROWS") == {"code": "EARLY_ROWS", "count": 2, "year": "2025"}
    now = balance(yw, co)
    assert (now[CASH], now[SHARES]) == ((10000, 589150), (-10000, -500000))  # without an answer they stand in the opening balance, and the question stays open
    assert "code" in no(yw, co, "early_row_answer", answer="LATER", all=True)
    r = do(yw, co, "early_row_answer", answer="YEAR", all=True)
    assert (r["rows"], r["answer"]) == (2, "YEAR")
    assert [seen(yw, co, y)["early_open"] for y in (2025, 2026)] == [None, None] and "EARLY_ROWS" not in waits(yw, co)
    now = balance(yw, co)
    assert (now[CASH], now[SHARES]) == ((0, 599150), (0, -510000))
    do(yw, co, "early_row_answer", answer="OPENING", rows=[e["key"] for e in early])
    now = balance(yw, co)
    assert (now[CASH], now[SHARES]) == ((10000, 589150), (-10000, -500000))
    # an AI does not give the answer
    assert host(yw, co, "early_row_answer", answer="YEAR", all=True).get("ok") is False


def test_a_report_over_a_closed_and_an_open_year_is_taken_for_the_open_days(yw):
    """8.13"""
    co = firm(yw, "W6")
    yw["inst"].sql("INSERT INTO tfai_year_lock (company_id, year_start, year_end, act, note, proof, acted_by_id, acted_at) VALUES (%s, '2025-06-10', '2026-05-31', 'LOCK', 'Synthetic', '{}', %s, now())", [co["cid"], co["owner"]["id"]])
    more = [list(a) for a in LEDGER]
    more[0] = [CASH, "0.00", LEDGER[0][2] + [("2026-07-03", "Monthly fee", "", "10.00", "5,881.50")], ("6,130.00", "248.50", "5,881.50"), "5,881.50"]
    more[4] = [OFFICE, "0.00", LEDGER[4][2] + [("2026-07-03", "Monthly fee", "10.00", "", "222.50")], ("222.50", "0.00", "222.50"), "222.50"]
    sid, _ = bring(yw, co, "general ledger.pdf", pages(ledger(co["legal"], more, end="Aug 31, 2026")), folder="2026/28-Ledger-Report")
    r = report(yw, co, sid, 2026)
    if r["state"] == "STOPPED":  # the folder of 2026 holds a report that begins earlier: that is no other year
        raise AssertionError(r["checks"])
    assert (r["left_out"]["reason"], [(p["from"], p["to"], p["rows"]) for p in r["left_out"]["parts"]]) == ("YEAR_CLOSED", [("2025-06-10", "2026-05-31", 10)])
    assert balance(yw, co) == {}
    assert no(yw, co, "year_import", fiscal_year=2025)["code"] == "E-YEAR-LOCKED"


# ---------------------------------------------------------------- 3. versions and the second report
def test_a_new_version_shows_the_rows_that_changed_and_the_earlier_one_stays(yw):
    """8.8, 8.12: two rows of the new export differ; the version before can still be read."""
    co = firm(yw, "W7")
    first, _ = bring(yw, co, "export 1.pdf", pages(ledger(co["legal"])))
    more = [list(a) for a in LEDGER]
    more[0] = [CASH, "0.00", LEDGER[0][2][:3] + [("2026-03-02", "Monthly fee", "", "15.00", "5,889.00")], ("6,130.00", "241.00", "5,889.00"), "5,889.00"]
    more[4] = [OFFICE, "0.00", [LEDGER[4][2][0], ("2026-03-02", "Monthly fee", "15.00", "", "215.00")], ("215.00", "0.00", "215.00"), "215.00"]
    second, _ = bring(yw, co, "export 2.pdf", pages(ledger(co["legal"], more)))
    r = report(yw, co, second)
    assert r["state"] == "USED" and (r["changes"]["added"], r["changes"]["missing"], r["changes"]["changed"]) == (0, 0, 2)
    assert [(x["what"], x["day"], x["account"], x["before"], x["after"]) for x in r["changes"]["rows"]] == [("CHANGED", "2026-03-02", OFFICE, 1250, 1500), ("CHANGED", "2026-03-02", CASH, -1250, -1500)] or \
        [(x["what"], x["day"], x["account"], x["before"], x["after"]) for x in r["changes"]["rows"]] == [("CHANGED", "2026-03-02", CASH, -1250, -1500), ("CHANGED", "2026-03-02", OFFICE, 1250, 1500)]
    assert balance(yw, co)[CASH] == (0, 588900)
    old = report(yw, co, first)["ledger_report_id"]
    assert yw["inst"].sql("SELECT count(*) FROM tfai_ledger_detail_line WHERE company_id = %s AND report_id = %s", [co["cid"], old]) == [(10,)]


def test_a_ledger_that_differs_from_the_trial_balance_waits_and_is_taken_when_both_agree(yw):
    """8.2 (check 6), 8.10: the account and both amounts are named; a new trial balance solves it without a further step."""
    co = firm(yw, "W8")
    wrong = [(CASH, "5,891.50", ""), (HST, "", "114.00"), (SHARES, "", "5,000.00"), (SALES, "", "990.00"), (OFFICE, "212.50", "")]
    bring(yw, co, "trial balance 1.pdf", pages(trial(co["legal"], wrong)))
    sid, _ = bring(yw, co, "general ledger.pdf", pages(ledger(co["legal"])))
    r = report(yw, co, sid)
    assert r["state"] == "STOPPED" and balance(yw, co) == {}
    six = next(c for c in r["checks"] if c["no"] == 6)
    assert sorted((f["account"], f["expected"], f["found"]) for f in six["found"]) == [(SALES, -99000, -100000), (HST, -11400, -10400)]
    assert waits(yw, co) == {"REPORT_STOPPED": 1}  # the ledger itself is stopped: the year waits for it
    assert ledger_step(yw, co) == (False, ["general ledger.pdf"])
    r = do(yw, co, "year_import", fiscal_year=2025)  # the press changes nothing while both still differ
    assert (r["files"], r["again"], r["solved"]) == (0, 1, 0)
    bring(yw, co, "trial balance 2.pdf", pages(trial(co["legal"])))
    assert report(yw, co, sid)["state"] == "USED" and balance(yw, co)[HST] == (0, -10400)
    assert ledger_step(yw, co) == (True, [])


# ---------------------------------------------------------------- 4. pictures
def picture(w, co, name, rows, sid=None, c=None):
    """The reading of an AI: the account stands on every row, as its instructions say."""
    if sid is None:
        sid, c = bring(w, co, name, "PICTURE")
        assert report(w, co, sid)["state"] == "WAITING" and report(w, co, sid)["unread"] is True
    r = host(w, co, "extraction_submit", source_id=sid, copy_file_id=c["file_id"], host="claude", model="synthetic-model-1", observed_revision=c["m1"]["head_revision"],
             classification={"kind": "LEDGER_EXPORT", "evidence": ["heading"]}, values=[val("as_of", "2026-05-31", 1), val("period_start", "2025-06-10", 2)], table=table(rows))
    assert r.get("ok") is True, r
    return sid, c


def by_host(change=lambda rows: rows):
    out = [["date", "account", "description", "debit", "credit", "balance"]]
    for title, opening, rows, total, _ in LEDGER:
        plain = lambda v: v.replace(",", "")  # noqa: E731
        out += [["", title, "Starting Balance", "", "", opening], *[[d, title, t, plain(a), plain(b), plain(v)] for d, t, a, b, v in rows], ["", title, "Totals and Ending Balance", *map(plain, total)]]
    return [change(out)]


def test_a_picture_that_an_ai_read_counts_after_one_confirmation_of_the_whole(yw):
    """8.9, 8.14, 8.19: the file waits for the AI, then for one person; the total of each account is shown; a stale page confirms nothing."""
    co = firm(yw, "W9")
    sid, c = picture(yw, co, "scan.pdf", by_host())
    r = report(yw, co, sid)
    assert (r["state"], r["medium"], r["rows"]) == ("WAITING", "AI", 10) and "FAIL" not in results(r).values() and balance(yw, co) == {}
    one = seen(yw, co, report_id=r["report_id"])
    assert {a["key"]: (a["dr"], a["cr"], a["end"]) for a in one["accounts"]}[CASH] == (613000, 23850, 589150) and len(one["lines"]) == 10
    assert host(yw, co, "ledger_reading_confirm", report_id=r["report_id"], content_sha256=r["content_sha256"]).get("ok") is False or balance(yw, co) == {}
    assert no(yw, co, "ledger_reading_confirm", report_id=r["report_id"], content_sha256="0" * 64)["code"] == "E-VALUE-CHANGED"
    done = do(yw, co, "ledger_reading_confirm", report_id=r["report_id"], content_sha256=r["content_sha256"])
    assert (done["state"], done["rows"]) == ("USED", 10)
    assert balance(yw, co) == {a: (0, m) for a, m in MOVED.items()}
    assert no(yw, co, "ledger_reading_confirm", report_id=r["report_id"], content_sha256=r["content_sha256"])["code"] == "E-STATE-TRANSITION"


def test_a_picture_that_was_read_wrongly_stops_before_anybody_confirms_it(yw):
    co = firm(yw, "WA")

    def wrong(rows):
        return [[*r[:4], "228.00", r[5]] if r[4] == "226.00" else r for r in rows]
    sid, c = picture(yw, co, "scan.pdf", by_host(wrong))
    r = report(yw, co, sid)
    assert r["state"] == "STOPPED" and failed(r)[3][0][:3] == ("BALANCE", 1, CASH)
    assert no(yw, co, "ledger_reading_confirm", report_id=r["report_id"], content_sha256=r["content_sha256"])["code"] == "E-STATE-TRANSITION"


# ---------------------------------------------------------------- 5. the other reports
TITLES = {
    "Account Transactions": "GL_DETAIL", "Trial Balance": "TRIAL_BALANCE", "Profit and Loss": "PROFIT_LOSS", "Balance Sheet": "BALANCE_SHEET", "Cash Flow": "CASH_FLOW", "Sales Tax Report": "SALES_TAX",
    "Payroll Wages and Taxes": "PAYROLL", "Payroll Benefits and Deductions": "PAYROLL_BENEFITS", "Income by Customer": "INCOME_BY_CUSTOMER", "Aged Receivables": "AR_AGING", "Purchases by Vendor": "PURCHASES_BY_VENDOR",
    "Aged Payables": "AP_AGING", "Customer Credits": "CUSTOMER_CREDITS", "Account Balances": "ACCOUNT_BALANCES", "Tax Lines": "TAX_LINES",
}


def test_the_fifteen_reports_are_known_by_their_title_and_period(yw):
    """8.11"""
    for title, kind in TITLES.items():
        rd = yw["inst"].sql("SELECT tfai_wave_read(%s, 'CAD')", [printed([[[title], ["CO-W1 Synthetic"], ["Date Range: Jun 10, 2025 to May 31, 2026"], ["Name", "Total"], ["Synthetic line", "10.00"]]])])[0][0]
        assert (rd["kind"], rd["from"], rd["to"]) == (kind, "2025-06-10", "2026-05-31"), title
    rd = yw["inst"].sql("SELECT tfai_wave_read(%s, 'CAD')", [printed([[["Shopping list"], ["Name", "Total"], ["Synthetic line", "10.00"]]])])[0][0]
    assert rd["kind"] is None


def test_a_further_report_is_kept_and_compared_where_its_period_fits(yw):
    """8.11: the profit and loss of the year agrees or its account is named; the one of a quarter is kept without a comparison."""
    co = firm(yw, "WB")
    bring(yw, co, "general ledger.pdf", pages(ledger(co["legal"])))

    def result(name, sales, start="Jun 10, 2025", end="May 31, 2026"):
        lines = [["Profit and Loss"], [co["legal"]], [f"Date Range: {start} to {end}"], ["Accounts", "Total"], ["Income"], [SALES, sales], ["Operating Expenses"], [OFFICE, "212.50"]]
        sid, _ = bring(yw, co, name, [lines])
        return report(yw, co, sid)
    r = result("profit and loss.pdf", "1,000.00")
    assert (r["state"], r["kind"], r["rows"]) == ("KEPT", "PROFIT_LOSS", 5)
    assert r["compare"]["state"] in ("SAME", "NONE")  # NONE: the kind of the two accounts is not known without the chart of accounts
    assert result("quarter.pdf", "1,000.00", end="Aug 31, 2025")["compare"]["state"] == "NO_PERIOD"
    assert balance(yw, co) == {a: (0, m) for a, m in MOVED.items()}  # a kept report changes no figure


def test_the_page_of_the_reports_shows_the_report_of_wave_as_it_was_read(yw):
    """17.26 of the next version, step 7: a year that is kept in Wave shows Wave's own figures; the exact days count first, then the nearest report of the year."""
    co = firm(yw, "WE")

    def lines(sales, end, basis="Accrual"):
        return [["Profit and Loss"], [co["legal"]], [f"Date Range: Jun 10, 2025 to {end}"], [f"Report Type: {basis}"], ["Accounts", "Total"], ["Income"], [SALES, sales], ["Operating Expenses"], [OFFICE, "212.50"]]
    for name, *what in (("quarter.pdf", "700.00", "Aug 31, 2025"), ("year.pdf", "1,000.00", "May 31, 2026"), ("year paid.pdf", "900.00", "May 31, 2026", "Cash Basis")):
        bring(yw, co, name, [lines(*what)])

    def look(**p):
        r = do(yw, co, "book_report", report="PROFIT_LOSS", fiscal_year=2025, **p)
        assert r["books"] == "WAVE" and "table" not in r and r["wave"]["state"] == "READ", r
        return r["wave"]
    w = look()
    assert w["rows"] == [["Accounts", "Total"], ["Income"], [SALES, "1,000.00"], ["Operating Expenses"], [OFFICE, "212.50"]] and (w["count"], w["exact"], "other_basis" in w) == (5, True, False)
    assert (w["file"]["name"], w["file"]["from"], w["file"]["to"], w["file"]["basis"]) == ("year.pdf", "2025-06-10", "2026-05-31", "ACCRUAL") and w["file"]["source_id"] in w["originals"]
    assert sorted((x["to"], x["basis"]) for x in w["others"]) == [("2025-08-31", "ACCRUAL"), ("2026-05-31", "CASH")]
    assert look(basis="PAYMENT")["file"]["name"] == "year paid.pdf"
    # days without a report of their own get the nearest one, and the page says so; each of the others can be opened
    x = look(**{"from": "2025-06-10", "to": "2025-08-31"})
    assert (x["file"]["name"], x["exact"]) == ("quarter.pdf", True)
    x = look(**{"from": "2025-09-01", "to": "2025-11-30"})
    assert x["file"]["name"] == "year.pdf" and "exact" not in x
    assert look(wave=next(o["report_id"] for o in w["others"] if o["to"] == "2025-08-31"))["file"]["name"] == "quarter.pdf"
    assert [r["wave"] for r in do(yw, co, "book_report", fiscal_year=2025)["reports"] if r.get("wave")] == [{"from": "2025-06-10", "to": "2026-05-31"}]


def test_a_stopped_report_holds_the_year_only_when_the_reconciliation_uses_its_figures(yw):
    """A stopped report of another kind, or a trial balance of a day outside the year, stays visible as stopped and holds nothing."""
    co = firm(yw, "WC")
    bring(yw, co, "general ledger.pdf", pages(ledger(co["legal"])))
    other = [["Profit and Loss"], ["Another Synthetic Company"], ["Date Range: Jun 10, 2025 to May 31, 2026"], ["Accounts", "Total"], ["Income"], [SALES, "1,000.00"]]
    kept, _ = bring(yw, co, "profit and loss.pdf", [other])
    later, _ = bring(yw, co, "trial balance of august.pdf", pages(trial("Another Synthetic Company", day="Aug 31, 2026")))
    assert [report(yw, co, x)["state"] for x in (kept, later)] == ["STOPPED", "STOPPED"] and waits(yw, co) == {}
    same, _ = bring(yw, co, "trial balance.pdf", pages(trial("Another Synthetic Company")))
    assert report(yw, co, same)["state"] == "STOPPED" and waits(yw, co) == {"REPORT_STOPPED": 1}


def test_a_ledger_in_use_that_differs_from_a_later_trial_balance_names_every_account(yw):
    co = firm(yw, "WD")
    bring(yw, co, "general ledger.pdf", pages(ledger(co["legal"])))
    wrong = [(CASH, "5,891.50", ""), (HST, "", "114.00"), (SHARES, "", "5,000.00"), (SALES, "", "990.00"), (OFFICE, "212.50", "")]
    bring(yw, co, "trial balance.pdf", pages(trial(co["legal"], wrong)))
    gaps = yw["inst"].sql("SELECT gaps FROM tfai_fiscal_period f CROSS JOIN LATERAL tfai_check_ledger(%s, %s, f) q WHERE f.id = %s", [co["cid"], co["owner"]["id"], co["2025"]])[0][0]
    assert [sorted(g["account"].split(", ")) for g in gaps if g["code"] == "SECOND_REPORT_DIFFERS"] == [sorted([SALES, HST])], gaps
    note = json.dumps(yw["inst"].sql("SELECT tfai_report_trial_balance(%s, 2025, f) FROM tfai_fiscal_period f WHERE f.id = %s", [co["cid"], co["2025"]])[0][0])
    assert "does not agree with the trial balance of 2026-05-31. Accounts that differ: " in note and SALES in note and HST in note


# ---------------------------------------------------------------- 6. one press
@pytest.fixture(scope="module")
def pw(tmp_path_factory, bootstrapped):
    """An installation in which nothing of the Inbox is accepted beforehand."""
    import uuid

    from operations import bk_agent_client as sig

    from .b19_world import Inst
    from .conftest import synth_email
    from .test_wp09a_backup import binding_of, register_agent
    tmp = tmp_path_factory.mktemp("year-press")
    inst = Inst("yprs", tmp).install()
    first = tmp / "first.pw"
    first.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-yprs"), "--password-file", str(first))
    w = {"inst": inst, "cred": sig.parse_code(register_agent(inst, "k4-yprs", authority=False)), "binding": binding_of(inst), "main": fid("main"), "cos": {}}
    clock(w, NOW)
    co = company(inst, "P1")
    co["home"], co["legal"] = fid("homeP1"), "CO-P1 Synthetic"
    bind(w, co)
    for role in ("INBOX", "PROCESSED"):
        rid, folder, _ = request_root(w, co, role)
        chain = [co["home"], w["main"], MY_DRIVE]
        co["roots"][role] = {"folder_id": folder, "chain": chain, "version": ok(report_root(w, co, rid, chain))["root_version"]}
    with psycopg.connect(inst.super_url(), autocommit=False) as c:
        c.execute("SET LOCAL session_replication_role = replica")
        c.execute("INSERT INTO tfai_fiscal_period (company_id, label, start_date, end_date, kind, status, reason, settings_version_no, year_name) VALUES (%s, 'FY2026-05-31', '2025-06-10', '2026-05-31', 'SHORT', 'OPEN', 'FIRST_YEAR', 1, '2025')", [co["cid"]])
    w["co"] = co
    yield w


def test_one_press_takes_every_paper_of_the_year_and_names_each_file(pw):
    """8.1, 8.10: found = processed + waiting + refused; a second press does not take anything twice."""
    from .test_r1c_clients import entry, look, progress
    from .test_wp02_intake import reg_body, register
    co = pw["co"]
    made = [("general ledger.csv", WAVE, sheet(ledger(co["legal"])).encode()), ("trial balance.csv", WAVE, sheet(trial(co["legal"])).encode()), ("june.csv", "2025/21-Banking", b"date,amount\n2025-06-12,5000.00\n"),
            ("other year.csv", "2024/21-Banking", b"date,amount\n2024-06-12,1.00\n")]
    all_files = [(n, f, *files(pw, co, data, media=CSV)) for n, f, data in made]
    items = [entry(i, n, f) for n, f, i, _ in all_files]
    rid, _ = look(pw, co, *items)
    ok(progress(pw, co, rid, items, run_state="DONE", folders=["2025", "2025/21-Banking", WAVE, "2024", "2024/21-Banking"]))
    groups = lambda: {g["kind"]: (g["found"], g["processed"], g["waiting"], g["refused"]) for g in seen(pw, co)["files"]}  # noqa: E731
    assert groups() == {"BANKING": (1, 0, 1, 0), "LEDGER_REPORT": (2, 0, 2, 0)}
    do(pw, co, "inbox_decide", decision="REJECT", files=[{"file_id": items[2]["file_id"], "revision": items[2]["revision"]}], reason="Twice in the folder")
    # the press is a person's: an AI is refused
    assert host(pw, co, "year_import", fiscal_year=2025).get("ok") is False
    r = do(pw, co, "year_import", fiscal_year=2025)
    assert (r["fiscal_year"], r["files"], r["again"]) == (2025, 2, 0)
    rid, now = look(pw, co, *items)
    assert [now[i["file_id"]]["state"] for i in items] == ["PENDING", "PENDING", "HELD", "HELD"]
    for (name, _, i, c) in all_files[:2]:
        assert ok(register(pw, co, reg_body(pw, co, i, c, name=name, request_id=rid)))["outcome"] == "REGISTERED"
    assert groups() == {"BANKING": (1, 0, 0, 1), "LEDGER_REPORT": (2, 2, 0, 0)}
    names = {n["name"]: (n["state"], n.get("reason")) for g in seen(pw, co)["files"] for n in g["names"]}
    assert names == {"general ledger.csv": ("PROCESSED", None), "trial balance.csv": ("PROCESSED", None), "june.csv": ("REFUSED", "Twice in the folder")}
    assert do(pw, co, "year_import", fiscal_year=2025)["files"] == 0


# ---------------------------------------------------------------- 7. the PDF as Wave prints it
# The layout of a real "Account Transactions" (found in the test of go-live 1 with a real year), with the invented accounts of above: the group below the
# name of an account, amounts with a dollar sign, the balance change on a line of its own, a line without an amount, two lines at the foot of each page,
# the head of the table on the first page only, name and group again where a page begins within an account.
GROUPS = {CASH: "Under: Asset > Cash and Bank", HST: "Under: Liability > Sales Tax on Sales and Purchases", "Savings Account": "Under: Asset > Cash and Bank", SHARES: "Under: Equity > Business Owner Contribution",
          SALES: "Under: Income > Income", OFFICE: "Under: Expense > Operating Expense"}
REAL = [
    (CASH, "0.00", [("Jun 12, 2025", "Shares issued", "5,000.00", "", "5,000.00"), ("Jul 01, 2025", "Maple Computers", "", "226.00", "4,774.00"), ("Jul 15, 2025", "Acme Industrial INV-7", "1,130.00", "", "5,904.00"),
                    ("Mar 02, 2026", "Monthly fee", "", "12.50", "5,891.50")], ("6,130.00", "238.50", "5,891.50"), "5,891.50"),
    # the tax of a purchase comes first: a liability below zero
    (HST, "0.00", [("Jul 01, 2025", "Maple Computers", "26.00", "", "-26.00"), ("Jul 15, 2025", "Acme Industrial INV-7", "", "130.00", "104.00")], ("26.00", "130.00", "104.00"), "104.00"),
    ("Savings Account", "0.00", [], ("0.00", "0.00", "0.00"), "0.00"),
    (SHARES, "0.00", [("Jun 12, 2025", "Shares issued", "", "5,000.00", "5,000.00")], ("0.00", "5,000.00", "5,000.00"), "5,000.00"),
    (SALES, "0.00", [("Jul 15, 2025", "Acme Industrial INV-7", "", "1,000.00", "1,000.00")], ("0.00", "1,000.00", "1,000.00"), "1,000.00"),
    (OFFICE, "0.00", [("Jul 01, 2025", "Maple Computers", "200.00", "", "200.00"), ("Mar 02, 2026", "Monthly fee", "12.50", "", "212.50")], ("212.50", "0.00", "212.50"), "212.50"),
]


def dollars(v):
    return v and ("-$" + v[1:] if v[0] == "-" else "$" + v)


def under(title):
    """The group stands in the first column, and in the second when it is long."""
    return [GROUPS[title]] if len(GROUPS[title]) < 40 else ["", GROUPS[title]]


def wave(name, cuts=(), merged=(), accounts=None, change=None):
    """The pages of the report. cuts: (account, line) before which a new page begins, the line counted from the name; 2 is the starting balance.
    merged: the accounts whose group runs into the first row of the next page."""
    out, last = [[["Account Transactions"], [name], ["Date Range: Apr 01, 2025 to Aug 09, 2026"], ["Report Type: Accrual (Paid & Unpaid)"], [c.upper() for c in HEAD]]], None
    for title, opening, rows, total, moved in accounts or REAL:
        lines = [[title], under(title), ["Starting Balance", "", "", "", dollars(opening)], *[[d, t, dollars(a), dollars(b), dollars(v)] for d, t, a, b, v in rows], ["Totals and Ending Balance", "", *map(dollars, total)],
                 ["Balance Change"], ["", "", "", "", dollars(moved)], ["", "Difference between starting and ending balances"]]
        lines = change(title, lines) if change else lines
        for n, c in enumerate(lines):
            if (title, n) in cuts:
                out.append([] if n == 0 else [[title]] if title in merged else [[title], under(title)])
                c = [c[0], f"{GROUPS[title]} {c[1]}", *c[2:]] if title in merged else c
            out[-1].append(c)
    return [p + [[f"Account Transactions - {name}", "Created on Aug 09, 2026"], ["Date Range: Apr 01, 2025 to Aug 09, 2026", f"Page {n} / {len(out)}"]] for n, p in enumerate(out, 1)]


# where the pages of the real report break: within the rows, after the totals, before the lone amount, between two accounts
BREAKS = [(CASH, 5), (HST, 6), ("Savings Account", 5), (SALES, 0), (OFFICE, 4)]


def test_the_report_as_wave_prints_it_is_read_and_used(yw):
    co = firm(yw, "R1")
    assert failed(judged(yw, co, wave(co["legal"]))) == {}
    for cut in [(a, n) for a, _, rows, _, _ in REAL for n in range(2, 7 + len(rows))]:  # a page may begin before any line below the group
        assert failed(judged(yw, co, wave(co["legal"], [cut]))) == {}, cut
    assert failed(judged(yw, co, wave(co["legal"], [(HST, 4)], [HST]))) == {}
    pages_ = wave(co["legal"], [*BREAKS, (HST, 4)], [])
    sid, _ = bring(yw, co, "account transactions.pdf", pages_)
    r = report(yw, co, sid)
    assert (r["state"], r["rows"], r["pages"], r["from"], r["to"], r["basis"]) == ("USED", 10, 7, "2025-04-01", "2026-08-09", "ACCRUAL") and results(r) == ALL_PASS
    assert {a: m for a, m in balance(yw, co).items() if m != (0, 0)} == {a: (0, m) for a, m in MOVED.items()}
    # the text of a row holds nothing of the group that ran into it
    texts = yw["inst"].sql("SELECT x ->> 'text' FROM jsonb_array_elements(tfai_wave_read(%s, 'CAD') -> 'rows') x", [printed(wave(co["legal"], [(HST, 4)], [HST]))])
    assert sorted({t for t, in texts}) == ["Acme Industrial INV-7", "Maple Computers", "Monthly fee", "Shares issued"]
    # the second report goes with it
    bring(yw, co, "trial balance.pdf", pages(trial(co["legal"])))
    assert report(yw, co, sid)["second"]["state"] == "SAME"


def test_what_is_wrong_in_the_report_as_wave_prints_it_is_still_found(yw):
    co = firm(yw, "R2")

    def of(account, act):
        return lambda title, lines: act(lines) if title == account else lines
    rules = lambda parts: {no: {x[0] for x in found} for no, found in failed(judged(yw, co, parts)).items()}  # noqa: E731
    assert rules(wave(co["legal"], change=of(CASH, lambda k: k[:4] + k[5:])))[2] == {"ROW_MISSING_OR_CHANGED"}                      # a row is missing
    assert "BALANCE" in rules(wave(co["legal"], change=of(CASH, lambda k: k[:4] + [[*k[4][:3], "$228.00", k[4][4]]] + k[5:])))[3]   # one digit
    whole = wave(co["legal"], BREAKS)
    assert "PAGES" in rules(whole[:1] + whole[2:])[2]                                                                              # a page is missing
    assert rules(wave(co["legal"], change=of(CASH, lambda k: k[:-4])))[2] == {"ACCOUNT_NOT_ENDED"}                                  # the end of an account
    # a name on two lines, or a group on two lines, is not put together: the reading stops there
    assert rules(wave(co["legal"], change=of(SALES, lambda k: [["Consulting and"], *k])))[2] == {"UNDATED"}
    assert rules(wave(co["legal"], change=of(SALES, lambda k: [k[0], k[1], ["Income"], *k[2:]])))[2] == {"UNDATED"}
    # the name of an account that sounds like a label is a name
    named = [("Opening Balance Equity" if a[0] == SHARES else a[0], *a[1:]) for a in REAL]
    GROUPS["Opening Balance Equity"] = GROUPS[SHARES]
    rd = yw["inst"].sql("SELECT tfai_wave_read(%s, 'CAD')", [printed(wave(co["legal"], BREAKS, accounts=named))])[0][0]
    assert rd.get("error") is None and [a["key"] for a in rd["accounts"]] == [a[0] for a in named]


def moved(w):
    """After a migration the Worker and the script in Google answer to the schema that is there now."""
    w["binding"] = binding_of(w["inst"])
    w["inst"].__dict__.pop("_webs", None)


def test_a_report_that_the_earlier_program_stopped_is_used_after_one_press(tmp_path_factory, bootstrapped):
    """The file stays where it is: its text is held, and the press reads it again with the program of today."""
    w = make(tmp_path_factory.mktemp("year-old"), "yold")
    clock(w, NOW)
    inst, co = w["inst"], firm(w, "R3")
    here, tools = _functions(inst), inst.sql("SELECT name, md5(t::text) FROM tfai_tool t ORDER BY 1")
    inst.manage("migrate", "--database", "operator", "banking", "0064_papers")
    assert _head(inst) == 78
    moved(w)
    sid, _ = bring(w, co, "account transactions.pdf", wave(co["legal"], BREAKS))
    assert report(w, co, sid)["state"] == "STOPPED" and balance(w, co) == {}
    inst.manage("migrate", "--database", "operator", "--noinput")
    assert _head(inst) == 82 and _functions(inst) == here and inst.sql("SELECT name, md5(t::text) FROM tfai_tool t ORDER BY 1") == tools
    moved(w)
    assert report(w, co, sid)["state"] == "STOPPED"  # nothing happens without the press of a person
    r = do(w, co, "year_import", fiscal_year=2025)
    assert (r["files"], r["again"], r["solved"]) == (0, 1, 1)
    assert report(w, co, sid)["state"] == "USED" and results(report(w, co, sid)) == ALL_PASS
    assert {a: m for a, m in balance(w, co).items() if m != (0, 0)} == {a: (0, m) for a, m in MOVED.items()}


# ---------------------------------------------------------------- 8. the way back
def test_the_release_goes_back_and_forward_and_keeps_the_answers_of_a_person(tmp_path_factory, bootstrapped):
    w = make(tmp_path_factory.mktemp("year-back"), "yback")
    clock(w, NOW)
    inst, co = w["inst"], firm(w, "K1")
    bring(w, co, "general ledger.pdf", pages(ledger(co["legal"])))
    here = _functions(inst)
    tools = inst.sql("SELECT name, md5(t::text) FROM tfai_tool t ORDER BY 1")
    # what a program read is read again from the file: it stands in no way
    inst.manage("migrate", "--database", "operator", "banking", "0054_invoice_review")
    assert _head(inst) == 68 and not [f for f in _functions(inst) if "tfai_wave" in f[0] or "early" in f[0]]
    inst.manage("migrate", "--database", "operator", "--noinput")
    assert _head(inst) == 82 and _functions(inst) == here and inst.sql("SELECT name, md5(t::text) FROM tfai_tool t ORDER BY 1") == tools
    # the answer of a person does
    inst.sql("INSERT INTO tfai_early_row (company_id, entry_date, account, description, debit_minor, credit_minor, nth, answer, answered_by_id, answered_at) VALUES (%s, '2025-05-20', 'Synthetic', 'Synthetic', 100, 0, 1, 'YEAR', %s, now())", [co["cid"], co["owner"]["id"]])
    p = inst.manage("migrate", "--database", "operator", "banking", "0054_invoice_review", check=False)
    assert p.returncode != 0 and "E-WAVE-HISTORY" in p.stdout + p.stderr and _head(inst) == 69, "the migration after it went back, this one stays"
