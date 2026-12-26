"""REL-R1-UPD-001 to -005 (docs/design/TFAI_REL_R1_Review_Build_Note.md section 9): the corrections of the release check
TFAI-RR-REL-R1-005 (FSD 1.0 Part B FU-3, FU-17, FU-18; INT-015, CORE-007, LED-002, LED-010, NFR-021).

Every refusal below was an accepted import, or a wrong figure, at schema head 37. Synthetic data only: the layouts are
invented after the kinds they stand for."""
import json
import time
import uuid
from concurrent.futures import ThreadPoolExecutor

import psycopg
import pytest

from .test_rel_r1_formats import CHART, SECTION_ARGS, SECTIONS
from .test_rel_r1_pdf import (GL_HEAD, GL_ROWS, TB_ROWS, confirm, counts, line, pdf, put, read, reconcile, refused, report,
                              statement, table)
from .test_rel_r1_use import MARCH, TB, TB_COLS, arrive, drive_world, first_use, st_args
from .test_rel_r1_use import statement as statement_csv
from .test_wp02_intake import ok
from .test_wp03_dependency import val
from .test_wp03_formats import parse, source, start
from .test_wp05_match import CHQ

COLS = GL_ROWS[0][0]
CARD = "2100 Card"
TB_HEAD = [("as_of", "2026-03-31")]


@pytest.fixture(scope="module")
def fw(tmp_path_factory, bootstrapped):
    return drive_world(tmp_path_factory, "upd")


@pytest.fixture
def w(fw):
    return first_use(fw)


def agent_csv(fw, w, text, name="file.csv"):
    """A CSV of the Inbox whose text the agent sent: the statement and ledger imports take it, and the AI host can read it."""
    data = text.encode()
    start(fw, w["co"])
    doc = source(fw, w["co"], data, name=name)
    assert ok(parse(fw, w["co"], *doc, data))["outcome"] == "EXTRACTED"
    return doc


def used(w):
    """Statements, ledger reports and ledger snapshots of the company."""
    return w["i"].sql("SELECT (SELECT count(*) FROM tfai_statement WHERE company_id = %s), (SELECT count(*) FROM "
                      "tfai_ledger_report WHERE company_id = %s), (SELECT count(*) FROM tfai_ledger_snapshot "
                      "WHERE company_id = %s)", [w["cid"]] * 3)[0]


def st_reading(w, doc, **kw):
    vals = [("period_start", "2026-03-01"), ("period_end", "2026-03-31"), ("opening_balance", "10000.00"),
            ("closing_balance", "12395.90")]
    for n, (d, t, a) in enumerate(MARCH, 1):
        vals += [(f"line.{n}.date", d), (f"line.{n}.amount", a), (f"line.{n}.description", t)]
    rec = read(w, doc, "BANK_STATEMENT", vals, account_last4="4321", **kw)
    confirm(w, rec)
    return rec["record_id"]


def gl_reading(w, doc, pages=GL_ROWS, head=GL_HEAD, **kw):
    rec = read(w, doc, "LEDGER_EXPORT", head, table=table(pages), **kw)
    confirm(w, rec)
    return rec["record_id"]


def gl_csv(fw, w, rows, head=("2026-01-01", "2026-03-31"), **over):
    """The rows of one general ledger as a CSV export with its period above them."""
    text = "\n".join([f"From,{head[0]}", f"To,{head[1]}"] + [line(r) for r in rows]) + "\n"
    return dict({"source_id": arrive(fw, w["co"], text, "gl.csv"), "kind": "GL_DETAIL", "columns": {c: c for c in rows[0]}},
                **over)


def imported(w, args):
    return w["i"].ok(w["own"], "ledger_report_import", company_id=w["cid"], **args)


def openings(w, rep):
    return w["i"].sql("SELECT openings FROM tfai_ledger_report WHERE id = %s", [rep["report_id"]])[0][0]


# ---------------------------------------------------------------------------------------------- REL-R1-UPD-001
@pytest.mark.req("SRC-007")
@pytest.mark.req("INT-015")
def test_a_file_that_gave_a_statement_gives_no_ledger_report_through_a_reading(fw, w):
    doc = agent_csv(fw, w, statement_csv())
    w["i"].ok(w["own"], "statement_import", **st_args(w, doc[0]))
    before = used(w)
    gl = gl_reading(w, doc)
    assert refused(w, "ledger_report_import", record_id=gl, kind="GL_DETAIL")[0] == "E-INPUT-KIND"
    tb = gl_reading(w, doc, TB_ROWS, TB_HEAD, supersedes_record_id=gl)
    assert refused(w, "trial_balance_import", record_id=tb)[0] == "E-INPUT-KIND"
    assert used(w) == before == (1, 0, 0)
    other = pdf(fw, w["co"], "both.pdf")  # a file of any type: a PDF read as a statement first
    st = st_reading_april(w, other)
    w["i"].ok(w["own"], "statement_import", company_id=w["cid"], record_id=st)
    gl = gl_reading(w, other, supersedes_record_id=st)
    assert refused(w, "ledger_report_import", record_id=gl, kind="GL_DETAIL")[0] == "E-INPUT-KIND"


def st_reading_april(w, doc):
    rec = read(w, doc, "BANK_STATEMENT", [
        ("period_start", "2026-04-01"), ("period_end", "2026-04-30"), ("opening_balance", "12395.90"),
        ("closing_balance", "12390.90"), ("line.1.date", "2026-04-02"), ("line.1.amount", "-5.00"),
        ("line.1.description", "FEE")], account_last4="4321")
    confirm(w, rec)
    return rec["record_id"]


@pytest.mark.req("SRC-007")
@pytest.mark.req("INT-015")
@pytest.mark.parametrize("tool", ["ledger_report_import", "trial_balance_import"])
def test_a_file_that_gave_a_ledger_report_through_a_reading_gives_no_statement(fw, w, tool):
    doc = agent_csv(fw, w, statement_csv())
    gl = tool == "ledger_report_import"
    rec = gl_reading(w, doc) if gl else gl_reading(w, doc, TB_ROWS, TB_HEAD)
    w["i"].ok(w["own"], tool, company_id=w["cid"], record_id=rec, **({"kind": "GL_DETAIL"} if gl else {}))
    before = used(w)
    assert refused(w, "statement_import", **{k: v for k, v in st_args(w, doc[0]).items() if k != "company_id"})[0] == (
        "E-INPUT-KIND")
    assert refused(w, "statement_import", record_id=st_reading(w, doc, supersedes_record_id=rec))[0] == "E-INPUT-KIND"
    assert used(w) == before and before[0] == 0


@pytest.mark.req("SRC-007")
@pytest.mark.parametrize("first", ["ledger", "statement"])
def test_two_imports_at_the_same_time_cannot_both_use_one_file_through_a_reading(fw, w, first):
    i, own = w["i"], w["own"]
    doc = agent_csv(fw, w, statement_csv())
    led = ("ledger_report_import", dict(company_id=w["cid"], record_id=gl_reading(w, doc), kind="GL_DETAIL"))
    st = ("statement_import", st_args(w, doc[0]))
    one, two = (led, st) if first == "ledger" else (st, led)
    call = "SELECT tfai_api_call(%s, %s::jsonb, %s::jsonb)"

    def args(c):
        return [c[0], json.dumps(i.cred(own)), json.dumps(c[1], default=str)]

    with psycopg.connect(i.app_dsn()) as a, psycopg.connect(i.app_dsn(), autocommit=True) as b, \
            ThreadPoolExecutor(1) as pool:
        res = a.execute(call, args(one)).fetchone()[0]
        assert res["ok"] is True, res
        waiting = pool.submit(lambda: b.execute(call, args(two)).fetchone()[0])
        blocked = False
        for _ in range(100):
            blocked = i.sql("SELECT %s = ANY (pg_blocking_pids(%s))", [a.info.backend_pid, b.info.backend_pid])[0][0]
            if blocked:
                break
            time.sleep(0.05)
        assert blocked and not waiting.done()
        a.commit()
        assert waiting.result(timeout=30)["code"] == "E-INPUT-KIND"
    assert used(w) == ((0, 1, 1) if first == "ledger" else (1, 0, 0))


@pytest.mark.req("SRC-007")
def test_the_use_of_a_reading_keeps_the_kind_a_user_declared_and_is_guarded(fw, w):
    """The decision itself, for the kinds the Operator path declares (source_candidate) and for a call without a caller."""
    i, own, cid = w["i"], w["own"], w["cid"]

    def use(sid, how):
        with psycopg.connect(i.super_url()) as c:  # inside a tool call's context, rolled back
            d = c.execute("SELECT pg_get_functiondef('public.tfai_reading_use_do(uuid, uuid, text)'::regprocedure)"
                          ).fetchone()[0]
            c.execute(d.replace("PERFORM public.tfai_call_guard(p_company, NULL);", ""))
            try:
                c.execute("SELECT public.tfai_reading_use_do(%s, %s, %s)", [cid, sid, how])
                return "OK"
            except psycopg.Error as e:
                return e.diag.message_primary
            finally:
                c.rollback()

    declared = i.register(own, cid, statement_csv().encode() + uuid.uuid4().hex.encode(), "declared.csv", "text/csv")
    export = i.register(own, cid, TB.encode() + uuid.uuid4().hex.encode(), "declared-2.csv", "text/csv",
                        kind="LEDGER_SNAPSHOT")
    agents, _ = agent_csv(fw, w, statement_csv())
    assert [(use(s, "LEDGER"), use(s, "STATEMENT")) for s in (declared, export, agents)] == [
        ("E-INPUT-KIND", "OK"), ("OK", "E-INPUT-KIND"), ("OK", "OK")]
    f = "public.tfai_reading_use_do(uuid, uuid, text)"
    assert i.sql("SELECT has_function_privilege('public', %s, 'EXECUTE'), has_function_privilege('tfai_app', %s, 'EXECUTE')",
                 [f, f]) == [(False, True)]
    with psycopg.connect(i.app_dsn(), autocommit=True) as c, pytest.raises(psycopg.Error):
        c.execute("SELECT public.tfai_reading_use_do(%s, %s, 'LEDGER')", [cid, agents])
    for f in ("tfai_ledger_names_period(text,date,boolean)", "tfai_ledger_date_doubt(text,jsonb,text,date,date)"):
        assert i.sql("SELECT has_function_privilege('tfai_app', %s, 'EXECUTE')", ["public." + f]) == [(False,)], f


# ---------------------------------------------------------------------------------------------- REL-R1-UPD-002
def account(name, opening, rows, closing, sums=("", "")):
    return [["", name, "Starting Balance", "", "", opening], *[[d, name, t, dr, cr, b] for d, t, dr, cr, b in rows],
            ["", name, "Ending Balance", *sums, closing]]


BLANK = [COLS, *account("A", "100.00", [("2026-03-03", "PAPER", "20.00", "", "")], "100.00")]


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.parametrize("rows, field, rule", [
    (BLANK, "row 4", "OPENING_PLUS_MOVEMENTS"),  # the review's example: 100.00, debit 20.00 without balance, 100.00
    # the last row without a balance, after rows that settle the side
    ([COLS, *account("A", "100.00", [("2026-03-03", "X", "20.00", "", "120.00"), ("2026-03-04", "Y", "5.00", "", "")],
                     "120.00")], "row 5", "OPENING_PLUS_MOVEMENTS"),
    # a row without a balance between two that have one
    ([COLS, *account("A", "100.00", [("2026-03-03", "X", "20.00", "", "120.00"), ("2026-03-04", "Y", "5.00", "", ""),
                                     ("2026-03-05", "Z", "1.00", "", "121.00")], "121.00")], "row 5", None),
    # the second account of the report, of the other side
    ([COLS, *account("A", "0.00", [("2026-03-03", "X", "20.00", "", "20.00")], "20.00"),
      *account("B", "-7.00", [("2026-03-03", "X", "", "20.00", "")], "14.00")], "row 7", "OPENING_PLUS_MOVEMENTS"),
    # rows out of their place
    ([COLS, ["2026-03-03", "A", "X", "20.00", "", "120.00"], *account("A", "100.00", [], "120.00")], "row 3", "OPENING_FIRST"),
    ([COLS, *account("A", "100.00", [], "100.00"), ["2026-03-03", "A", "X", "20.00", "", ""]], "row 4", "CLOSING_LAST"),
    ([COLS, BLANK[1], BLANK[1], *BLANK[2:]], "row 3", "OPENING_FIRST"),
], ids=["example", "last", "between", "second-account", "opening-below", "row-below", "two-openings"])
def test_movements_that_do_not_lead_to_the_closing_balance_are_refused(fw, w, rows, field, rule):
    rec = read(w, pdf(fw, w["co"], "gl.pdf"), "LEDGER_EXPORT", GL_HEAD, table=table([rows]))
    for confirmed in (False, True):  # the user's confirmation cannot repair the arithmetic
        if confirmed:
            confirm(w, rec)
        out = w["i"].call(w["own"], "ledger_report_import", company_id=w["cid"], record_id=rec["record_id"], kind="GL_DETAIL")
        assert (out["code"], out["field"], out.get("rule")) == ("E-LEDGER-BALANCE", field, rule), out
    # and as CSV: the same rows, two lines lower
    out = w["i"].call(w["own"], "ledger_report_import", company_id=w["cid"], **gl_csv(fw, w, rows))
    assert (out["code"], out.get("rule")) == ("E-LEDGER-BALANCE", rule), out
    assert counts(w) == (0, 0)
    assert w["i"].sql("SELECT count(*) FROM tfai_ledger_detail_line WHERE company_id = %s", [w["cid"]]) == [(0,)]


@pytest.mark.req("LED-010")
@pytest.mark.parametrize("how", ["pdf", "csv"])
def test_a_general_ledger_with_blank_running_balances_is_read_right(fw, w, how):
    """A bank account, one overdrawn, a card (credit-normal), one in credit: rows without a running balance count."""
    rows = [COLS,
            *account("A", "100.00", [("2026-03-03", "X", "20.00", "", ""), ("2026-03-04", "Y", "", "50.00", "70.00")], "70.00"),
            *account("B", "10.00", [("2026-03-03", "X", "", "30.00", ""), ("2026-03-04", "Y", "", "5.00", "")], "-25.00"),
            *account("C", "200.00", [("2026-03-03", "X", "", "30.00", ""), ("2026-03-04", "Y", "50.00", "", "180.00")],
                     "180.00"),
            *account("D", "-5.00", [("2026-03-03", "X", "", "3.00", ""), ("2026-03-05", "Z", "1.00", "", "")], "-3.00"),
            *account("E", "9.00", [], "9.00")]
    rep = report(w, pdf(fw, w["co"], "gl.pdf"), [rows], GL_HEAD, "GL_DETAIL")[1] if how == "pdf" else imported(
        w, gl_csv(fw, w, rows))
    # debit less credit; nothing moves on E, so its side cannot be told
    assert openings(w, rep) == {"A": 10000, "B": 1000, "C": -20000, "D": 500, "E": None}
    assert rep["row_count"] == 8


# ---------------------------------------------------------------------------------------------- REL-R1-UPD-003
SPLIT = [[["account", "name", "debit", "credit"], ["1010", "Chequing", "500.00", ""], ["2000", "Payable", "", "500.00"]],
         [["5010", "Supplies", "100.00", ""], ["4000", "Sales", "", "100.00"]],
         [["Total", "", "600.00", "600.00"]]]


def pages(*numbered, count=None):
    return {"pages": [{"page": n, "rows": [line(r) for r in rows]} for n, rows in numbered],
            "page_count": count or len(numbered), "confidence": 0.98}


@pytest.mark.req("LED-002")
@pytest.mark.req("NFR-021")
def test_a_trial_balance_must_agree_with_its_printed_totals(fw, w):
    def tb(rows, confirmed=True):
        rec = read(w, pdf(fw, w["co"], "tb.pdf"), "LEDGER_EXPORT", TB_HEAD, table=table(rows))
        if confirmed:
            confirm(w, rec)
        out = w["i"].call(w["own"], "trial_balance_import", company_id=w["cid"], record_id=rec["record_id"])
        return out.get("code"), out.get("field"), out.get("rule")

    def printed(where):
        return "E-LEDGER-BALANCE", where, "PRINTED_TOTAL"

    assert tb([SPLIT[0], SPLIT[2]]) == printed("row 4")  # the review's example: 500/500 left of a report that prints 600/600
    assert tb([SPLIT[0], SPLIT[2]], confirmed=False) == printed("row 4")
    assert tb(put(SPLIT, 2, 0, 3, "610.00")) == printed("row 6")
    assert tb(put(put(SPLIT, 2, 0, 2, "610.00"), 2, 0, 3, "610.00")) == printed("row 6")
    assert tb(SPLIT[:2]) == printed("total")  # no total row: that nothing is missing cannot be shown
    assert tb(put(SPLIT, 1, 0, 0, "")) == ("E-MAP-INVALID", "row 4", None)  # figures of no account
    assert counts(w) == (0, 0)
    assert tb(SPLIT) == (None, None, None)
    # section totals before the last one, the total named in the other column, one balance column
    named = [[*SPLIT[0], ["", "Total Assets", "500.00", "500.00"], *SPLIT[1], ["", "TOTAL", "600.00", "600.00"]]]
    assert tb(named) == (None, None, None)
    one = [["account", "balance"], ["1010", "500.00"], ["2000", "-500.00"], ["Total", "0.00"]]
    assert tb([one]) == (None, None, None)
    assert tb(put([one], 0, 3, 1, "1.00")) == printed("row 4")


@pytest.mark.req("LED-002")
def test_a_trial_balance_csv_that_contradicts_its_own_total_is_refused(fw, w):
    args = dict(as_of="2026-03-31", columns=TB_COLS)
    bad = arrive(fw, w["co"], TB + "Total,,5000.00,5100.00\n", "tb.csv")
    assert refused(w, "trial_balance_import", source_id=bad, **args) == ("E-LEDGER-BALANCE", "row 5")
    for tail in ("", "Total,,5000.00,5000.00\n"):  # a CSV is complete by its bytes: a total row is not required
        good = arrive(fw, w["co"], TB + tail, "tb.csv")
        w["i"].ok(w["own"], "trial_balance_import", company_id=w["cid"], source_id=good, **args)


@pytest.mark.req("LED-010")
@pytest.mark.req("NFR-021")
def test_the_totals_an_account_prints_are_those_of_its_rows(fw, w):
    """Two entries that cancel each other, left out of a page: the running balance and the closing balance still agree."""
    rows = [COLS, ["", CHQ, "Starting Balance", "", "", "100.00"], ["2026-03-03", CHQ, "A", "50.00", "", "150.00"],
            ["2026-03-04", CHQ, "B", "", "50.00", "100.00"], ["2026-03-05", CHQ, "C", "5.00", "", "105.00"],
            ["", CHQ, "Totals and Ending Balance", "55.00", "50.00", "105.00"]]

    def gl(some):
        rec = gl_reading(w, pdf(fw, w["co"], "gl.pdf"), [some])
        out = w["i"].call(w["own"], "ledger_report_import", company_id=w["cid"], record_id=rec, kind="GL_DETAIL")
        return out.get("code"), out.get("field"), out.get("rule")

    assert gl(rows[:2] + rows[4:]) == ("E-LEDGER-BALANCE", "row 4", "PRINTED_TOTAL")
    assert gl(put([rows], 0, 5, 3, "56.00")[0]) == ("E-LEDGER-BALANCE", "row 6", "PRINTED_TOTAL")
    assert counts(w) == (0, 0)
    assert gl(rows) == (None, None, None)
    assert gl(put([rows], 0, 5, 3, "155.00")[0]) == (None, None, None)  # a total that counts the opening balance


@pytest.mark.req("INT-015")
@pytest.mark.req("NFR-021")
def test_the_pages_of_a_reading_are_all_there_in_order_and_confirmed(fw, w):
    sid, copy = pdf(fw, w["co"], "tb.pdf")
    base = dict(company_id=w["cid"], source_id=sid, copy_file_id=copy["file_id"], host="claude", model="m",
                observed_revision=copy["m1"]["head_revision"], classification={"kind": "LEDGER_EXPORT", "evidence": ["h"]},
                values=[val("as_of", "2026-03-31")])
    a, b, c = SPLIT

    def submit(t):
        out = w["i"].call(w["own"], "extraction_submit", **{**base, "table": t})
        return out.get("code"), out.get("field"), out.get("rule")

    gap = ("E-INPUT-VALUES", "table", "PAGES")
    assert submit(pages((1, a), (3, c))) == gap  # page 2 left out
    assert submit(pages((1, a), (3, c), count=3)) == gap
    assert submit(pages((1, a), (2, c), count=3)) == gap  # a page renumbered, the count kept
    assert submit(pages((1, a), (1, b), (2, c))) == gap
    assert submit(pages((2, b), (1, a), (3, c))) == gap
    assert submit({k: v for k, v in pages((1, a)).items() if k != "page_count"})[0] == "E-INPUT-VALUES"
    for n in (0, "3", 2.5, None):
        assert submit({**pages((1, a), (2, b), (3, c)), "page_count": n})[0] == "E-INPUT-VALUES", n
    # the pages are the server's own value; the rows of a ledger export come in the table only
    for values in ([val("report_pages", "1-3")], [val("row.1", "account"), val("row.2", "1010")]):
        assert w["i"].code(w["own"], "extraction_submit", **{**base, "values": values}) == "E-INPUT-VALUES"
    # a report that is pages 4 to 6 of a longer document, with an empty page
    rec = w["i"].ok(w["own"], "extraction_submit", **{**base, "table": pages((4, a), (5, []), (6, b), (7, c))})
    assert [(v["value"], v["locator"]) for v in rec["values"] if v["key"] == "report_pages"] == [("4-7", {"page": 7})], rec
    shown = [v for v in rec["values"] if v["key"] != "report_pages" and v["present"]]
    w["i"].web_call(w["own"], "extraction_confirm", company_id=w["cid"], record_id=rec["record_id"], decisions=[
        {"value_id": v["value_id"], "value_sha256": v["value_sha256"], "decision": "CONFIRM",
         "page_seen": v["locator"]["page"]} for v in shown])
    assert refused(w, "trial_balance_import", record_id=rec["record_id"])[0] == "E-VALUE-UNCONFIRMED"
    confirm(w, {**rec, "values": [v for v in rec["values"] if v["key"] == "report_pages"]})
    w["i"].ok(w["own"], "trial_balance_import", company_id=w["cid"], record_id=rec["record_id"])


# ---------------------------------------------------------------------------------------------- REL-R1-UPD-004
PLAIN = ["date", "account", "description", "debit", "credit"]


def march(opening, cols=PLAIN):
    """The March entries of the bank account without running balances; ``opening``: the cells of the opening row, or none."""
    rows = [["2026-03-03", CHQ, "OFFICE DEPOT", "", "84.10"], ["2026-03-12", CHQ, "DEPOSIT INV-2001", "2500.00", ""],
            ["2026-03-25", CHQ, "MONTHLY FEE", "", "20.00"]]
    return [cols, *([["", CHQ, "Opening Balance", *opening]] if opening else []),
            *[r + [""] * (len(cols) - 5) for r in rows]]


@pytest.mark.req("BNK-014")
@pytest.mark.req("LED-010")
@pytest.mark.parametrize("rows, opening, balance, state", [
    (march(("10000.00", "")), 1000000, "12395.90", "COMPLETE"),           # printed as a debit
    (march(("", "10000.00")), -1000000, "-7604.10", "INCOMPLETE"),        # printed as a credit: overdrawn
    (march(("0.00", "")), 0, "2395.90", "INCOMPLETE"),                    # known to be zero
    (march(None), None, None, "INCOMPLETE"),                              # no opening row
    (march(("", "")), None, None, "INCOMPLETE"),                          # an opening row that shows no figure
    (march(("", "", "10000.00"), COLS), None, None, "INCOMPLETE"),        # a balance whose side nothing settles
    ([*march(("", "", "10000.00"), COLS)[:4], ["2026-03-25", CHQ, "MONTHLY FEE", "", "20.00", "12395.90"]],
     1000000, "12395.90", "COMPLETE"),                                    # one running balance settles it
    ([*march(None, COLS)[:3], ["2026-03-25", CHQ, "MONTHLY FEE", "", "20.00", "12395.90"],
      ["2026-03-31", CHQ, "NIL", "0.00", "", "12395.90"]], None, None, "INCOMPLETE"),  # a balance, but no side
], ids=["debit", "credit", "zero", "no-row", "empty", "no-side", "one-balance", "no-opening-no-side"])
def test_an_opening_balance_that_is_not_known_is_never_zero(fw, w, rows, opening, balance, state):
    statement(w, fw)
    rep = imported(w, gl_csv(fw, w, rows))
    assert openings(w, rep).get(CHQ) == opening
    run, rec = reconcile(w)
    got = w["i"].sql("SELECT ledger_balance_minor FROM tfai_recon_run WHERE id = %s", [run["run_id"]])[0][0]
    assert (got, rec["state"]) == (None if balance is None else round(float(balance) * 100), state), rec
    assert ("LEDGER_BALANCE_UNAVAILABLE" in rec["reasons"]) is (balance is None), rec


@pytest.mark.req("LED-010")
def test_an_opening_balance_that_is_not_printed_is_what_the_running_balance_says(fw, w):
    """No opening row, a running balance on every row: the side from the second row, the opening from the first."""
    statement(w, fw)
    rep = imported(w, gl_csv(fw, w, [COLS, *GL_ROWS[0][2:], GL_ROWS[1][0]]))
    assert openings(w, rep) == {CHQ: 1000000}
    _, rec = reconcile(w)
    assert (rec["state"], rec["reasons"]) == ("COMPLETE", []), rec


def month_gl(fw, w, first, last, code, opening, rows, closing):
    return imported(w, gl_csv(fw, w, [COLS, *account(code, opening, rows, closing)], (first, last)))


def month(w, acct, m):
    i, args = w["i"], dict(company_id=w["cid"], account_id=acct, month=m)
    run = i.ok(w["own"], "reconciliation_run", **args)
    for (item,) in i.sql("SELECT id FROM tfai_recon_item WHERE run_id = %s AND "
                         "tfai_recon_item_state(company_id, id, class) = 'PROPOSED'", [run["run_id"]]):
        i.dok(w["own"], "match_resolve", company_id=w["cid"], item_id=str(item), decision="CONFIRM")
    rep = i.ok(w["own"], "reconciliation_report", **args)
    bal = i.sql("SELECT statement_closing_minor, ledger_balance_minor FROM tfai_recon_run WHERE id = %s", [run["run_id"]])[0]
    return run, rep["state"], rep["reasons"], bal


@pytest.mark.req("BNK-008")
@pytest.mark.req("BNK-014")
def test_monthly_exports_next_to_each_other_and_overlapping_carry_a_bank_and_a_card(fw, w):
    """One export per month and one of both months, for a bank account and a card: the balances and what is carried."""
    i, own, cid, co = w["i"], w["own"], w["cid"], w["co"]
    card = i.settle(own, "account_register", company_id=cid, kind="CARD", currency="CAD", institution="Synthetic Card Co",
                    display_name="Visa", identifier="5511")["account_id"]
    i.dok(own, "reconciliation_rules_set", company_id=cid, reason="Synthetic rules with the card",
          rules={"tolerances": {"CAD": "0.00"}, "materiality": "100.00", "fx_rates": [],
                 "ledger_accounts": {w["acct"]: CHQ, card: CARD}})

    def st(acct, lines, period, opening, closing):
        text = "date,description,amount,ref\n" + "".join(f"{d},{t},{a},\n" for d, t, a in lines)
        out = i.ok(own, "statement_import", company_id=cid, source_id=arrive(fw, co, text, f"{closing}.csv"), account_id=acct,
                   mapping_id=w["smap"], period_start=period[0], period_end=period[1], opening=opening, closing=closing)
        assert out["balance_state"] == "BALANCED", out

    mar, apr = ("2026-03-01", "2026-03-31"), ("2026-04-01", "2026-04-30")
    st(w["acct"], MARCH, mar, "10000.00", "12395.90")
    st(w["acct"], [("2026-04-02", "CHQ 104", "-100.00")], apr, "12395.90", "12295.90")
    # the card: the statement shows what is owed; the April payment is in the ledger in March already
    st(card, [("2026-03-04", "ONLINE STORE", "-137.12"), ("2026-03-09", "CAFE", "-12.40")], mar, "50.00", "199.52")
    st(card, [("2026-04-01", "PAYMENT", "199.52"), ("2026-04-07", "FUEL", "-60.00")], apr, "199.52", "60.00")
    month_gl(fw, w, *mar, CHQ, "10000.00", [(d, t, *( ("", a[1:]) if a[0] == "-" else (a, "")), "") for d, t, a in MARCH],
             "12395.90")
    month_gl(fw, w, *apr, CHQ, "12395.90", [("2026-04-02", "CHQ 104", "", "100.00", "12295.90")], "12295.90")
    month_gl(fw, w, *mar, CARD, "50.00", [("2026-03-04", "ONLINE STORE", "", "137.12", ""),
                                          ("2026-03-09", "CAFE", "", "12.40", "199.52"),
                                          ("2026-03-31", "PAYMENT", "199.52", "", "0.00")], "0.00")
    month_gl(fw, w, *apr, CARD, "0.00", [("2026-04-07", "FUEL", "", "60.00", "60.00")], "60.00")
    assert month(w, w["acct"], "2026-03")[1:] == ("COMPLETE", [], (1239590, 1239590))
    assert month(w, w["acct"], "2026-04")[1:] == ("COMPLETE", [], (1229590, 1229590))
    first, _, _, bal = month(w, card, "2026-03")
    assert bal == (19952, 0)  # owed: 199.52 by the statement, 0.00 by the ledger, the payment outstanding
    second, state, reasons, bal = month(w, card, "2026-04")
    assert (state, reasons, bal) == ("COMPLETE", [], (6000, 6000)), second
    assert first["snapshot_id"] != second["snapshot_id"]
    # one export of both months, newer: April is read from it, with the same balance and nothing twice
    both = month_gl(fw, w, mar[0], apr[1], CARD, "50.00", [
        ("2026-03-04", "ONLINE STORE", "", "137.12", ""), ("2026-03-09", "CAFE", "", "12.40", "199.52"),
        ("2026-03-31", "PAYMENT", "199.52", "", "0.00"), ("2026-04-07", "FUEL", "", "60.00", "60.00")], "60.00")
    third, state, reasons, bal = month(w, card, "2026-04")
    assert (third["snapshot_id"], state, reasons, bal) == (both["snapshot_id"], "COMPLETE", [], (6000, 6000)), third


# ---------------------------------------------------------------------------------------------- REL-R1-UPD-005
def dated(a, b, top="", more=""):
    rows = [f"{a},{CHQ},PAPER,20.00,", f"{b},{CHQ},FEE,5.00,"]
    return top + "Date,Account,Memo,Debit,Credit\n" + "\n".join(rows) + "\n" + more


DATED = dict(kind="GL_DETAIL", columns={"date": "Date", "account": "Account", "description": "Memo", "debit": "Debit",
                                        "credit": "Credit"}, as_of="2026-05-31", period_start="2026-03-01")
US, CA = "%m/%d/%Y", "%d/%m/%Y"
WIDE = 'For,"January 1, 2026 to December 31, 2026"\n'
MARCH_ONLY = 'For,"March 1-April 30, 2026"\n'


@pytest.mark.req("INT-002")
@pytest.mark.req("LED-002")
@pytest.mark.parametrize("text, us, ca", [
    (dated("03/04/2026", "04/05/2026"), "row 2", "row 2"),                          # the review's example
    (dated("03/04/2026", "04/05/2026", WIDE), "row 3", "row 3"),                    # a period both ways stay in
    (dated("03/03/2026", "04/05/2026"), "row 3", "row 3"),                          # the first date is no doubt
    (dated("03/04/2026", "04/25/2026"), ["2026-03-04", "2026-04-25"], "row 3"),     # one date reads one way only
    (dated("25/04/2026", "03/04/2026"), "row 2", ["2026-04-25", "2026-04-03"]),
    (dated("03/03/2026", "04/04/2026"), ["2026-03-03", "2026-04-04"], ["2026-03-03", "2026-04-04"]),  # the same both ways
    (dated("03/04/2026", "04/05/2026", MARCH_ONLY), ["2026-03-04", "2026-04-05"], "row 3"),  # 4 May is outside
    (dated("03/04/2026", "04/05/2026", "For,2026-03-01 to 2026-04-30\n"), ["2026-03-04", "2026-04-05"], "row 3"),
    (dated("03/04/2026", "04/05/2026", "For,03/01/2026 to 04/30/2026\n"), "row 3", "row 3"),  # itself in that form
], ids=["none", "wide", "same-first", "us", "ca", "both-same", "period-words", "period-iso", "period-slashes"])
def test_dates_that_read_two_ways_are_taken_only_when_the_file_settles_them(fw, w, text, us, ca):
    for form, want in ((US, us), (CA, ca)):
        n = counts(w)
        args = dict(DATED, date_format=form, source_id=arrive(fw, w["co"], text + "\n" * (form == CA), "gl.csv"))
        if text.startswith("For,\"M") or text.startswith("For,2026-03"):
            args["as_of"] = "2026-04-30"
        if isinstance(want, list):
            rep = imported(w, args)
            got = w["i"].sql("SELECT entry_date::text FROM tfai_ledger_detail_line WHERE report_id = %s ORDER BY line_no",
                             [rep["report_id"]])
            assert [d for d, in got] == want
        else:
            out = w["i"].call(w["own"], "ledger_report_import", company_id=w["cid"], **args)
            assert out.get("ok") is not True and out["field"] == want, out
            assert counts(w) == n, "nothing is recorded by a refused import"


@pytest.mark.req("LED-002")
def test_the_period_the_caller_names_is_no_evidence_and_the_reading_is_the_way(fw, w):
    text = dated("03/04/2026", "04/05/2026")
    doc = agent_csv(fw, w, text)
    out = w["i"].call(w["own"], "ledger_report_import", company_id=w["cid"], source_id=doc[0], date_format=US,
                      **dict(DATED, as_of="2026-04-30"))  # the export does not print it
    assert (out["code"], out["field"], out["rule"]) == ("E-INPUT", "row 2", "DATE_AMBIGUOUS"), out
    rows = [COLS, ["", CHQ, "Starting Balance", "", "", "0.00"], ["2026-03-04", CHQ, "PAPER", "20.00", "", ""],
            ["2026-04-05", CHQ, "FEE", "5.00", "", ""], ["", CHQ, "Ending Balance", "", "", "25.00"]]
    rec = gl_reading(w, doc, [rows], [("as_of", "2026-04-30"), ("period_start", "2026-03-01")])
    w["i"].ok(w["own"], "ledger_report_import", company_id=w["cid"], record_id=rec, kind="GL_DETAIL")
    aged = arrive(fw, w["co"], "Customer,Date,Due,Total\nClient A,03/04/2026,04/05/2026,10.00\n", "ar.csv")
    assert refused(w, "ledger_report_import", source_id=aged, kind="AR_AGING", as_of="2026-05-31", date_format=US,
                   columns={"party": "Customer", "date": "Date", "due": "Due", "total": "Total"}) == ("E-INPUT", "row 2")


@pytest.mark.req("LED-001")
def test_a_heading_or_a_column_that_names_two_things_is_refused(fw, w):
    def chart(text):
        w["i"].ok(w["own"], "ledger_report_import", company_id=w["cid"], source_id=arrive(fw, w["co"], text, "chart.csv"),
                  kind="CHART_OF_ACCOUNTS", columns={"code": "code", "name": "name"}, as_of="2026-03-31")

    chart(CHART + "1099,Chequing\n")  # two accounts named Chequing
    got = refused(w, "ledger_report_import", source_id=arrive(fw, w["co"], SECTIONS, "gl.csv"), **SECTION_ARGS)
    assert got == ("E-MAP-INVALID", "row 6")
    clear = SECTIONS.replace("Chequing,,,,,,,", f"{CHQ} Chequing,,,,,,,").replace("for Chequing", f"for {CHQ} Chequing")
    imported(w, dict(SECTION_ARGS, source_id=arrive(fw, w["co"], clear, "gl.csv")))
    twice = "Date,Account,Memo,Debit,Credit,Debit\n2026-03-03,A,X,1.00,,2.00\n"
    out = w["i"].call(w["own"], "ledger_report_import", company_id=w["cid"], source_id=arrive(fw, w["co"], twice, "gl.csv"),
                      **DATED)
    assert (out["code"], out["fields"]) == ("E-MAP-INVALID", ["Debit"]), out
    tb = "Account,Name,Debit,Credit,Debit\n1010,Chequing,5.00,5.00,1.00\n"
    out = w["i"].call(w["own"], "trial_balance_import", company_id=w["cid"], as_of="2026-03-31", columns=TB_COLS,
                      source_id=arrive(fw, w["co"], tb, "tb.csv"))
    assert (out["code"], out["fields"]) == ("E-MAP-INVALID", ["Debit"]), out


# ---------------------------------------------------------------------------------------------- the migration
@pytest.mark.req("OPS-015")
def test_the_corrections_are_reversible_and_come_back_the_same(tmp_path_factory, bootstrapped):
    """44 -> 37 -> 44 with a reading imported: every function, privilege and tool text, and the rows."""
    fw = drive_world(tmp_path_factory, "updrev")
    w = first_use(fw)
    i = w["i"]
    _, rep = report(w, pdf(fw, w["co"], "gl.pdf"), GL_ROWS, GL_HEAD, "GL_DETAIL")

    def state():
        return i.sql("SELECT (SELECT schema_head FROM tfai_instance), (SELECT md5(string_agg(pg_get_functiondef(p.oid) || "
                     "coalesce(p.proacl::text, '') || p.proowner, '|' ORDER BY p.oid::regprocedure::text COLLATE \"C\")) "
                     "FROM pg_proc p WHERE pronamespace = 'public'::regnamespace AND prokind = 'f'), "
                     "(SELECT md5(string_agg(t::text, '|' ORDER BY name)) FROM tfai_tool t), "
                     "to_regprocedure('public.tfai_reading_use_do(uuid, uuid, text)') IS NOT NULL, "
                     "(SELECT count(*) FROM tfai_ledger_report)")[0]

    here = state()
    for _ in range(2):
        res = i.manage("migrate", "--database", "operator", "banking", "0023_rel_r1_use", check=False)
        assert res.returncode == 0, res.stdout + res.stderr
        old = state()
        assert (old[0], old[3], old[4]) == (37, False, here[4]) and old[1] != here[1] and old[2] != here[2]
        res = i.manage("migrate", "--database", "operator", "--noinput", check=False)
        assert res.returncode == 0, res.stdout + res.stderr
        i.accept_inbox()  # the forward step delivered the two functions again
        assert state() == here
    assert here[0] == 63
    assert w["i"].ok(w["own"], "ledger_report_import", company_id=w["cid"], record_id=rep["record_id"], kind="GL_DETAIL")[
        "outcome"] == "UNCHANGED"
