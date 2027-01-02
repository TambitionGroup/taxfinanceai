# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7: how fast the pages of the bookkeeping open when the books hold 20,000 entry lines (R-263, R-267, R-270, R-272, R-273; criterion 15.35). The times are those of the
database that GitHub gives to the test run. Every name, number and amount is made up."""
import json
import time
from pathlib import Path

import psycopg
import pytest

from .test_book_reports import ALL
from .test_ledger_book import bank, year_id
from .test_sale_papers import NOW, own_year
from .test_settle_papers import company, confirm
from .test_wp02_intake import at
from .test_wp15_registers import made

ENTRIES = 9800
EVIDENCE = Path(__file__).resolve().parents[1] / "ci-evidence"


@pytest.fixture(scope="module")
def big(tmp_path_factory, bootstrapped):
    """A company with 201 lines of bank statements that wait for their purpose, and entries typed by hand up to 20,000 lines."""
    w = made(tmp_path_factory, "spd", ledger=False, accept=False)
    inst = w["inst"]
    inst.as_delivered()
    at(inst, NOW)
    own_year(w)
    w = company(w, "SPA")
    bk = w["bk"]
    confirm(w, bank(w, "2026-05-01", "2026-05-31", [("2026-05-01", "SYNTHETIC DEPOSIT", "1000.00"), *((f"2026-05-{1 + n % 28:02d}", f"SYNTHETIC SHOP 5-{n}", "-1.00") for n in range(100))], "0.00"))
    confirm(w, bank(w, "2026-06-01", "2026-06-30", [(f"2026-06-{1 + n % 28:02d}", f"SYNTHETIC SHOP 6-{n}", "-1.00") for n in range(100)], "900.00"))
    with psycopg.connect(inst.super_url(), autocommit=False) as c:
        c.execute("SET LOCAL session_replication_role = replica")
        c.execute("INSERT INTO tfai_entry (company_id, entry_no, version_no, period_id, entry_date, kind, state, origin, description, line_count, total_minor, recorded_by_id, recorded_at) "
                  "SELECT %s, 1000 + n, 1, %s, date '2026-01-01' + n %% 180, CASE n %% 3 WHEN 0 THEN 'INCOME' WHEN 1 THEN 'COST' ELSE 'JOURNAL' END, 'POSTED', 'PERSON', 'Synthetic entry ' || n, 2, 100 + n, %s, now() FROM generate_series(1, %s) n",
                  [bk.cid, year_id(w), bk.owner["id"], ENTRIES])
        c.execute("INSERT INTO tfai_entry_line (company_id, entry_id, line_no, account_id, debit_minor, credit_minor, party, tag) SELECT e.company_id, e.id, s.n, a.id, CASE s.n WHEN 1 THEN e.total_minor ELSE 0 END, CASE s.n WHEN 2 THEN e.total_minor ELSE 0 END, "
                  "'Synthetic party ' || e.entry_no %% 200, CASE WHEN e.entry_no %% 10 = 0 THEN 'Project ' || e.entry_no %% 7 END "
                  "FROM tfai_entry e CROSS JOIN (VALUES (1, 'INCOME', 'Cash'), (2, 'INCOME', 'Sales and services'), (1, 'COST', 'Office'), (2, 'COST', 'Cash'), (1, 'JOURNAL', 'Office'), (2, 'JOURNAL', 'Company owes the owner')) s (n, kind, name) "
                  "JOIN tfai_chart_account a ON a.company_id = e.company_id AND a.name = s.name WHERE e.company_id = %s AND e.entry_no > 1000 AND e.kind = s.kind", [bk.cid])
        c.commit()
    inst.sql("ANALYZE")
    assert inst.sql("SELECT count(*) FROM tfai_entry_line WHERE company_id = %s", [bk.cid])[0][0] >= 20000
    return w


def opened(w, tool, times=10, **p):
    """The page is opened this many times over one connection, as the web app keeps it; the last answer and the slowest time in seconds. The call before them, which
    lets the database read its programs, is not counted. A parameter that is None is not sent."""
    i, slowest, r = w["inst"], 0, None
    s = i.web_session(w["bk"].owner)
    sent = json.dumps({k: v for k, v in {"company_id": w["bk"].cid, "fiscal_year": 2026, **p}.items() if v is not None})
    with psycopg.connect(i.app_dsn(), autocommit=True) as c:
        for n in range(times + 1):
            start = time.monotonic()
            r = c.execute("SELECT tfai_web_call(%s::jsonb, %s, %s, %s::jsonb)", [s["binding"], s["token"], tool, sent]).fetchone()[0]
            if n:
                slowest = max(slowest, time.monotonic() - start)
            assert r["ok"] is True, r
    return r, slowest


def inside(w, tool, **p):
    """The functions of the database that take the time of a page: calls, milliseconds with and without the functions that they call. Counting slows the page, so its time is taken apart from this."""
    i = w["inst"]
    db = i.sql("SELECT current_database()")[0][0]
    with psycopg.connect(i.super_url(), autocommit=True) as c:
        c.execute(f'ALTER ROLE tfai_app IN DATABASE "{db}" SET track_functions = \'all\'')
        c.execute("SELECT pg_stat_reset()")
    opened(w, tool, 1, **p)
    with psycopg.connect(i.super_url(), autocommit=True) as c:
        c.execute(f'ALTER ROLE tfai_app IN DATABASE "{db}" RESET track_functions')
        rows = []
        for _ in range(50):  # the counts arrive when the connection of the page has ended
            rows = rows or c.execute("SELECT funcname, calls, total_time, self_time FROM pg_stat_user_functions WHERE total_time >= 20 ORDER BY total_time DESC LIMIT 40").fetchall()
            if not rows:
                time.sleep(0.1)
        return ["{} {}x {:.0f} {:.0f}".format(*x) for x in rows]


def quick(w, name, tool, times, **p):
    """Each part opens within a second. The times of a run are kept with its evidence; for a part that needs more than half of that the functions that take it are listed."""
    slow = {k: inside(w, tool, **{**p, **v}) for k, (v, s) in times.items() if s >= 0.5}
    kept = {"seconds": {k: round(s, 3) for k, (_, s) in times.items()}, "functions": slow}
    if EVIDENCE.is_dir():
        (EVIDENCE / f"speed_{name}.json").write_text(json.dumps(kept, indent=1))
    assert max(s for _, s in times.values()) < 1, json.dumps(kept)


# 15.35
# n of the entries 1 to 9,800: 77, 770 to 779 and 7700 to 7799; the parties 17 and 170 to 179 have 49 entries each
@pytest.mark.parametrize("p,count", [({}, ENTRIES + 201), ({"offset": 5000}, ENTRIES + 201), ({"q": "synthetic entry 77"}, 111), ({"state": "CLARIFY"}, 201), ({"party": "Synthetic party 17"}, 539)],
                         ids=["first", "middle", "search", "waiting", "party"])
def test_a_page_of_fifty_opens_within_300_milliseconds(big, p, count):
    r, slowest = opened(big, "entry_list", **p)
    assert (len(r["rows"]), r["count"], r["all"]) == (50, count, ENTRIES + 201)
    assert slowest < 0.3, slowest


def test_one_entry_one_account_the_accounts_and_the_reconciliation_open_within_a_second(big):
    times = {}
    r, times["entry"] = opened(big, "entry_list", 3, id="5000")
    assert r["record"]["no"] == 5000
    r, times["accounts"] = opened(big, "book_account_list", 3)
    cash = next(a for a in r["accounts"] if a["name"] == "Cash")
    assert cash["entries"] > 6000
    r, times["account"] = opened(big, "entry_list", 3, account=cash["id"])
    assert (r["count"], len(r["rows"])) == (cash["entries"], 50)
    r, times["reconcile"] = opened(big, "book_check", 3)
    assert next(a["difference_minor"] for a in r["accounts"] if a["name"] == "Chequing") == 0
    r, times["bank lines"] = opened(big, "line_confirm_list", 3, state="ALL")
    assert len(r["lines"]) == 201
    assert max(times.values()) < 1, times


def test_every_report_opens_within_a_second(big):
    times = {}
    for report in (*ALL, "PAYROLL", "PAYROLL_BENEFITS"):
        r, seconds = opened(big, "book_report", 3, report=report)
        times[report] = {"report": report}, seconds
        assert (r["view"], r["books"]) == ("REPORT", "PAY" if report.startswith("PAYROLL") else "OWN"), report
    assert len(times) == 15
    quick(big, "reports", "book_report", times)


# The nine in one answer are what the PDF holds and what an assistant reads; no page asks for them together.
def test_every_internal_report_opens_within_a_second(big):
    times = {}
    parts = [x["part"] for x in opened(big, "internal_report", 1)[0]["parts"]]
    for part in parts:
        r, seconds = opened(big, "internal_report", 3, part=part)
        times[part] = {"part": part}, seconds
        assert r["report"]["part"] == part and r["report"]["sheets"], part
    assert len(parts) == 9
    quick(big, "internal_reports", "internal_report", times)
    r, together = opened(big, "internal_report", 2, part="ALL")
    assert [x["part"] for x in r["reports"]] == parts and together < 5, together


def test_the_dividend_plan_and_the_overview_open_within_a_second(big):
    r, seconds = opened(big, "dividend_get", 3, fiscal_year=None)
    assert len(r["limits"]["tests"]) == 3
    quick(big, "dividends", "dividend_get", {"dividends": ({"fiscal_year": None}, seconds)})
    r, seconds = opened(big, "worklist", 3)
    quick(big, "overview", "worklist", {"overview": ({}, seconds)})
