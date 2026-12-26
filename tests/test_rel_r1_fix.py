"""REL-R1-FIX-001 to -003 (docs/design/TFAI_REL_R1_Review_Build_Note.md section 10): the corrections of the release check
TFAI-RR-REL-R1-006 (FSD 1.0 Part B FU-3, FU-17, FU-18; INT-015, CORE-007, LED-002, LED-010, NFR-021).

At schema head 38 every contradicting total below (but the last one of a report), every date that is not the period and a
closing balance without a row number got through; the accepted cases were accepted. Synthetic data only: the layouts are
invented after the kinds they stand for."""
import pytest

from .test_rel_r1_pdf import GL_HEAD, confirm, counts, pdf, put, read, refused, report, table
from .test_rel_r1_upd import CA, COLS, DATED, SPLIT, TB_HEAD, US, account, dated, gl_csv, imported
from .test_rel_r1_use import TB, TB_COLS, arrive, drive_world, first_use
from .test_wp05_match import CHQ

PRINTED = "PRINTED_TOTAL"


@pytest.fixture(scope="module")
def fw(tmp_path_factory, bootstrapped):
    return drive_world(tmp_path_factory, "fix")


@pytest.fixture
def w(fw):
    return first_use(fw)


def stored(w):
    """Everything an import writes: reports, snapshots, the lines of each kind."""
    return w["i"].sql("SELECT " + ", ".join(f"(SELECT count(*) FROM {t} WHERE company_id = %s)" for t in (
        "tfai_ledger_report", "tfai_ledger_snapshot", "tfai_ledger_detail_line", "tfai_ledger_report_line",
        "tfai_ledger_aging_line")), [w["cid"]] * 5)[0]


def tried(fw, w, pages, head, tool, **args):
    """The outcome of a reading before and after the user confirms it: a contradiction is refused both times, the same."""
    rec = read(w, pdf(fw, w["co"], "report.pdf"), "LEDGER_EXPORT", head, table=table(pages))
    before = w["i"].call(w["own"], tool, company_id=w["cid"], record_id=rec["record_id"], **args)
    confirm(w, rec)
    after = w["i"].call(w["own"], tool, company_id=w["cid"], record_id=rec["record_id"], **args)
    if after.get("code"):
        assert before == after
        return after["code"], after.get("field"), after.get("rule"), after.get("account")
    assert before["code"] == "E-VALUE-UNCONFIRMED"
    return "RECORDED"


def no(where, name=None, rule=PRINTED):
    return "E-LEDGER-BALANCE", where, rule, name


def total(name, dr, cr, label="Total"):
    return ["", name, label, dr, cr, ""]


def moved(name, opening, rows, closing, *totals):
    """An account with total rows between its entries and its closing balance."""
    acct = account(name, opening, rows, closing)
    return [*acct[:-1], *totals, acct[-1]]


X = ("2026-03-03", "PAPER", "20.00", "", "120.00")
Y = ("2026-03-04", "CLIENT", "", "5.00", "115.00")
Z = ("2026-03-05", "INK", "1.00", "", "116.00")


# ---------------------------------------------------------------------------------------------- REL-R1-FIX-001
@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.req("NFR-021")
@pytest.mark.parametrize("rows, want", [
    (moved("A", "100.00", [X], "120.00", total("A", "0.00", "0.00")), no("row 4", "A")),         # the review's example
    (moved("A", "100.00", [X], "120.00", total("A", "0.00", "")), no("row 4", "A")),
    (moved("A", "100.00", [X], "120.00", total("A", "", "0.00")), no("row 4", "A")),
    (moved("A", "100.00", [X], "120.00", total("A", "", "")), "RECORDED"),                       # no figure is no total
    (moved("A", "100.00", [], "100.00", total("A", "0.00", "0.00")), "RECORDED"),                # nothing moved
    (moved("A", "100.00", [X, Y], "115.00", total("A", "20.00", "5.00")), "RECORDED"),
    (moved("A", "100.00", [X, Y], "115.00", total("A", "20.00", "")), no("row 5", "A")),         # a side left blank
    (moved("A", "100.00", [X, Y], "115.00", total("A", "9.00", "5.00"), total("A", "20.00", "5.00")), no("row 5", "A")),
    (moved("A", "100.00", [X, Y], "115.00", total("A", "20.00", "5.00"), total("A", "9.00", "5.00")), no("row 6", "A")),
    (moved("A", "100.00", [X, Y], "115.00", total("A", "0.00", "0.00"), total("A", "20.00", "5.00")), no("row 5", "A")),
    (moved("A", "100.00", [X, Y], "115.00", total("A", "20.00", "5.00"), total("A", "20.00", "5.00")), "RECORDED"),
    # the account named in the words of the total
    (moved("A", "100.00", [X], "120.00", total("Total for A", "0.00", "0.00")), no("row 4", "A")),
    (moved("A", "100.00", [X], "120.00", total("Total A", "20.00", "0.00")), "RECORDED"),
    (moved("A", "100.00", [X], "120.00", total("", "0.00", "0.00")), no("row 4")),               # no account named
    (moved("A", "100.00", [X], "120.00", total("", "20.00", "0.00")), "RECORDED"),
], ids=["example", "zero-debit", "zero-credit", "blank", "no-activity", "right", "half", "first-wrong", "second-wrong",
        "zero-then-right", "twice", "named-wrong", "named-right", "unnamed-wrong", "unnamed-right"])
def test_every_total_an_account_prints_is_checked_a_zero_included(fw, w, rows, want):
    n = stored(w)
    assert tried(fw, w, [[COLS, *rows]], GL_HEAD, "ledger_report_import", kind="GL_DETAIL") == want
    assert (stored(w) == n) is (want != "RECORDED")


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
def test_the_totals_of_pages_and_of_the_whole_general_ledger(fw, w):
    def gl(pages):
        return tried(fw, w, pages, GL_HEAD, "ledger_report_import", kind="GL_DETAIL")

    first, close = account("A", "100.00", [X, Y, Z], "116.00")[:-1], account("A", "100.00", [], "116.00")[-1]
    b = moved("B", "0.00", [("2026-03-06", "RENT", "7.00", "", "7.00")], "7.00", total("B", "7.00", "0.00"))
    #        1     2..4        5                           6         7                           8       9..12   13
    good = [[COLS, *first[:3], total("A", "20.00", "5.00")],
            [first[3], total("A", "1.00", "0.00", "Page total"), total("A", "21.00", "5.00"), close],
            [*b, total("Grand total", "28.00", "5.00", "")]]
    n = stored(w)
    assert gl(put(good, 0, 4, 3, "19.00")) == no("row 5", "A")                # the first page
    assert gl(put(good, 1, 1, 3, "2.00")) == no("row 7")                      # the second: a page's, REL-R1-RCK-001
    assert gl(put(good, 1, 2, 3, "1.00")) == no("row 8", "A")                 # the last of the account leaves rows out
    assert gl(put(good, 2, 4, 3, "0.00")) == no("row 14")                     # of the report
    assert gl(put(put(good, 2, 4, 3, "0.00"), 2, 4, 4, "0.00")) == no("row 14")
    assert gl([good[0], [first[3], good[1][1], close], good[2]]) == no("row 6", "A")  # a page total is not the account's
    assert gl([good[0], [first[3], close], good[2]]) == no("row 6", "A")      # an entry below the last total
    late = [good[0], good[1], [good[2][-1], *b]]
    assert gl(late) == no("row 10")                                           # the report's total above an account
    assert gl([good[0], good[1], [*b, total("Total", "28.00", "5.00", "")]][:3]) == "RECORDED"
    assert stored(w) != n
    n = stored(w)
    assert gl(good) == "RECORDED"
    # opening balances counted in the total of the report: 100.00 in debit
    assert gl([good[0], good[1], [*b, total("Grand total", "128.00", "5.00", "")]]) == "RECORDED"
    assert gl([good[0], good[1], [*b, total("Grand total", "28.00", "105.00", "")]]) == no("row 14")
    assert stored(w)[0] == n[0] + 2


@pytest.mark.req("LED-010")
def test_an_amount_column_prints_its_total_too(fw, w):
    cols = ["date", "account", "description", "amount", "balance"]

    def gl(tot, first="100.00", second="120.00", rest=None):
        rows = [cols, ["", "A", "Opening Balance", "", first], ["2026-03-03", "A", "X", "20.00", second],
                ["2026-03-04", "A", "Y", "-5.00", "115.00"], ["", "A", "Total", tot, ""],
                ["", "A", "Closing Balance", "", "115.00"]]
        if rest is not None:
            rows = rows[:3] + [["", "A", "Total", tot, ""], ["", "A", "Closing Balance", "", rest]]
        return tried(fw, w, [rows], GL_HEAD, "ledger_report_import", kind="GL_DETAIL")

    assert gl("0.00") == no("row 5", "A")
    assert gl("20.00") == no("row 5", "A")
    assert (gl("15.00"), gl("115.00"), gl("")) == ("RECORDED",) * 3
    # an opening balance is counted on the side of its account only: 20.00 in debit less 20.00 is no total of 0.00
    assert gl("0.00", "20.00", "40.00", "40.00") == no("row 4", "A")
    assert gl("40.00", "20.00", "40.00", "40.00") == "RECORDED"
    assert gl("-80.00", "100.00", "80.00", "80.00") == "RECORDED"  # an account in credit
    assert gl("120.00", "100.00", "80.00", "80.00") == no("row 4", "A")


@pytest.mark.req("LED-010")
def test_an_opening_balance_counts_in_the_total_of_its_own_side(fw, w):
    def gl(opening, balance, dr, cr):
        rows = moved("A", opening, [("2026-03-03", "X", "20.00", "", balance)], balance, total("A", dr, cr))
        return tried(fw, w, [[COLS, *rows]], GL_HEAD, "ledger_report_import", kind="GL_DETAIL")

    assert gl("100.00", "120.00", "120.00", "0.00") == "RECORDED"
    assert gl("100.00", "120.00", "20.00", "100.00") == no("row 4", "A")
    assert gl("100.00", "80.00", "20.00", "100.00") == "RECORDED"   # a card: the balance is owed
    assert gl("100.00", "80.00", "120.00", "0.00") == no("row 4", "A")


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
def test_a_closing_balance_printed_twice_is_the_same_one(fw, w):
    rows = [COLS, *account("A", "100.00", [X], "120.00")]
    again = ["", "A", "Closing Balance", "", "", "120.00"]
    blank = [COLS, *account("A", "100.00", [("2026-03-03", "PAPER", "20.00", "", "")], "100.00")]
    args = dict(head=GL_HEAD, tool="ledger_report_import", kind="GL_DETAIL")
    assert tried(fw, w, [[*blank, again]], **args) == no("row 5", "A", "CLOSING_LAST")
    assert counts(w) == (0, 0)
    assert tried(fw, w, [[*rows, again]], **args) == "RECORDED"


@pytest.mark.req("LED-002")
@pytest.mark.req("INT-015")
@pytest.mark.req("NFR-021")
def test_every_total_a_trial_balance_prints_is_checked(fw, w):
    def tb(pages):
        return tried(fw, w, pages, TB_HEAD, "trial_balance_import")

    n = stored(w)
    wrong, zero = ["Total", "", "610.00", "610.00"], ["Total", "", "0.00", "0.00"]
    assert tb([*SPLIT[:2], [wrong, SPLIT[2][0]]]) == no("row 6")              # hidden by a right one below it at head 38
    assert tb([*SPLIT[:2], [SPLIT[2][0], wrong]]) == no("row 7")
    assert tb([*SPLIT[:2], [zero, SPLIT[2][0]]]) == no("row 6")
    assert tb([*SPLIT[:2], [zero]]) == no("row 6")
    assert tb([[*SPLIT[0], ["Total", "", "500.00", "500.00"]], SPLIT[1]]) == no("row 5")  # rows below the last
    assert tb([SPLIT[0], SPLIT[2], SPLIT[1]]) == no("row 4")                  # above rows that it counts
    pair = [["1200", "Loan", "9.00", ""], ["2200", "Card", "", "9.00"]]
    assert tb([SPLIT[0], [["Total", "", "500.00", "500.00"]], [["1300", "Nil", "0.00", "0.00"]]]) == no("row 5")
    assert stored(w) == n
    pages = [[*SPLIT[0], ["Total", "", "500.00", "500.00"]], [*SPLIT[1], ["Total", "", "100.00", "100.00"]],
             [*pair, ["Total", "", "609.00", "609.00"]], [["Grand Total", "", "609.00", "609.00"]]]
    assert tb(put(put(pages, 1, 2, 2, "90.00"), 1, 2, 3, "90.00")) == no("row 7")
    assert tb(pages) == "RECORDED"


@pytest.mark.req("LED-002")
def test_a_trial_balance_csv_names_the_total_row_that_contradicts_it(fw, w):
    args = dict(as_of="2026-03-31", columns=TB_COLS)
    row = len(TB.splitlines()) + 1
    right = "Total,,5000.00,5000.00\n"
    for tail, where in (("Total,,0.00,0.00\n", row), ("Total,,5000.00,5100.00\n" + right, row),
                        (right + "Total,,0.00,0.00\n", row + 1), (right + "9999,Late,0.00,0.00\n", row + 1)):
        assert refused(w, "trial_balance_import", source_id=arrive(fw, w["co"], TB + tail, "tb.csv"), **args) == (
            "E-LEDGER-BALANCE", f"row {where}"), tail
    w["i"].ok(w["own"], "trial_balance_import", company_id=w["cid"], source_id=arrive(fw, w["co"], TB + right, "tb.csv"),
              **args)


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
def test_every_total_of_an_aging_is_checked_with_its_columns(fw, w):
    rows = [["party", "current", "days_1_30", "total"], ["Client A", "10.00", "", "10.00"],
            ["Client B", "", "5.00", "5.00"], ["Total", "10.00", "5.00", "15.00"]]

    def ar(some):
        return tried(fw, w, [some], TB_HEAD, "ledger_report_import", kind="AR_AGING")

    n = stored(w)
    assert ar(rows[:3] + [["Total", "0.00", "0.00", "0.00"]]) == no("row 4")
    assert ar(rows[:3] + [["Total", "0.00", "0.00", "0.00"], rows[3]]) == no("row 4")
    assert ar(rows[:3] + [["Total", "5.00", "10.00", "15.00"]]) == no("row 4")   # the columns changed over
    assert ar([rows[0], rows[1], rows[3], rows[2]]) == no("row 3")
    assert ar(rows[:3]) == no("total", rule=None)                                # as at head 38
    assert stored(w) == n
    assert ar(rows) == "RECORDED"


# ---------------------------------------------------------------------------------------------- REL-R1-FIX-002
@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
def test_a_closing_balance_that_does_not_follow_is_named_with_its_row(fw, w):
    late = ("2026-03-03", "X", "", "20.00", "")
    rows = [COLS, *account("A", "0.00", [("2026-03-03", "X", "20.00", "", "20.00")], "20.00"),
            *account("B", "-7.00", [late], "14.00"), *account("C", "1.00", [], "1.00")]
    n = stored(w)
    assert tried(fw, w, [rows[:5], rows[5:]], GL_HEAD, "ledger_report_import", kind="GL_DETAIL") == (
        no("row 7", "B", "OPENING_PLUS_MOVEMENTS"))
    out = w["i"].call(w["own"], "ledger_report_import", company_id=w["cid"], **gl_csv(fw, w, rows))
    assert (out["field"], out["account"], out["rule"]) == ("row 9", "B", "OPENING_PLUS_MOVEMENTS"), out
    # an export of one account, without an account column
    one = "Date,Memo,Debit,Credit,Balance\n,Starting Balance,,,100.00\n2026-03-03,X,20.00,,\n,Ending Balance,,,100.00\n"
    out = w["i"].call(w["own"], "ledger_report_import", company_id=w["cid"], source_id=arrive(fw, w["co"], one, "gl.csv"),
                      kind="GL_DETAIL", account_code=CHQ, as_of="2026-03-31", columns={
                          "date": "Date", "description": "Memo", "debit": "Debit", "credit": "Credit", "balance": "Balance"})
    assert (out["code"], out["field"], out["account"]) == ("E-LEDGER-BALANCE", "row 4", CHQ), out
    assert stored(w) == n


# ---------------------------------------------------------------------------------------------- REL-R1-FIX-003
@pytest.mark.req("LED-002")
@pytest.mark.req("INT-002")
@pytest.mark.parametrize("top", [
    '"Generated March 31, 2026"\n', '"March 31, 2026"\n', '"Printed on March 31, 2026 at 10:00"\n',
    "Generated,2026-03-31\n", '"Created March 1, 2026 to March 31, 2026 by J. Doe"\n', '"Lease ends to March 31, 2026"\n',
    '"Last reconciled as of March 31, 2026"\n', 'Generated,"March 1, 2026"\nBudget approved,"March 31, 2026"\n',
    '"Report date: March 31, 2026"\n', '"March 1, 2026","March 31, 2026"\n', 'As of,"March 31, 2026"\nPeriod,"January 1, 2026 to April 30, 2026"\n',
], ids=["generated", "alone", "printed", "iso", "sentence", "lease", "reconciled", "two", "report-date", "side-by-side", "two-ends"])
@pytest.mark.parametrize("cutoff", [True, False])
def test_a_date_that_is_not_the_period_of_the_report_settles_nothing(fw, w, top, cutoff):
    """03/04/2026 is 4 March or 3 April; an end on 31 March would leave the first only (the review's example)."""
    n = stored(w)
    for form in (US, CA):
        args = dict(DATED, date_format=form, source_id=arrive(
            fw, w["co"], dated("03/04/2026", "03/05/2026", top) + "\n" * (form == CA), "gl.csv"))
        for k in ("as_of", "period_start"):
            args.pop(k)
        if cutoff:
            args.update(as_of="2026-03-31", period_start="2026-03-01")
        out = w["i"].call(w["own"], "ledger_report_import", company_id=w["cid"], **args)
        assert (out["code"], out["field"], out["rule"]) == ("E-INPUT", f"row {top.count(chr(10)) + 2}", "DATE_AMBIGUOUS"), out
    assert stored(w) == n


@pytest.mark.req("LED-002")
@pytest.mark.req("INT-002")
@pytest.mark.parametrize("top", [
    'As of,"March 31, 2026"\n', '"As at 31 March 2026"\n', 'From,2026-03-01\nTo,2026-03-31\n',
    '"Period: March 1, 2026 - March 31, 2026"\n', '"March 1 - March 31, 2026"\n', '"For the period ended March 31, 2026"\n',
    'Report Period,2026-03-01 to 2026-03-31\nGenerated,"April 9, 2026"\n', "Date range,1 Mar 2026 to 31 Mar 2026\n",
    '"From March 1st, 2026 through March 31st, 2026"\n', "Period ending,2026-03-31\n",
    "Period,2026-03-01,2026-03-31\n", '"Between March 1 and March 31, 2026"\n',
], ids=["as-of", "as-at", "from-to", "period", "bare-range", "ended", "with-generated", "range", "ordinals", "ending", "two-cells", "between"])
def test_a_line_that_names_the_period_says_how_its_dates_read(fw, w, top):
    args = dict(DATED, as_of="2026-03-31", period_start="2026-03-01", date_format=US,
                source_id=arrive(fw, w["co"], dated("03/04/2026", "03/05/2026", top), "gl.csv"))
    rep = imported(w, args)
    assert w["i"].sql("SELECT entry_date::text FROM tfai_ledger_detail_line WHERE report_id = %s ORDER BY line_no",
                      [rep["report_id"]]) == [("2026-03-04",), ("2026-03-05",)]


@pytest.mark.req("LED-002")
def test_the_other_way_round_the_period_excludes_by_its_start_too(fw, w):
    """Day first: 03/04 is 3 April; read month first it is 4 March, before the first day the report prints."""
    for top, ok in (("From,2026-04-01\nTo,2026-04-30\n", True), ("Generated,2026-04-01\nTo,2026-04-30\n", False)):
        args = dict(DATED, as_of="2026-04-30", period_start="2026-04-01", date_format=CA,
                    source_id=arrive(fw, w["co"], dated("03/04/2026", "02/04/2026", top), "gl.csv"))
        out = w["i"].call(w["own"], "ledger_report_import", company_id=w["cid"], **args)
        assert out.get("rule") == (None if ok else "DATE_AMBIGUOUS"), out


# ---------------------------------------------------------------------------------------------- the migration
@pytest.mark.req("OPS-015")
def test_the_corrections_are_reversible_and_come_back_the_same(tmp_path_factory, bootstrapped):
    """44 -> 38 -> 44 with a reading imported: every function, privilege and tool text, and the rows."""
    fw = drive_world(tmp_path_factory, "fixrev")
    w = first_use(fw)
    i = w["i"]
    rows = [COLS, *moved("A", "100.00", [X], "120.00", total("A", "20.00", "0.00"))]
    report(w, pdf(fw, w["co"], "gl.pdf"), [rows], GL_HEAD, "GL_DETAIL")

    def state():
        return i.sql("SELECT (SELECT schema_head FROM tfai_instance), (SELECT md5(string_agg(pg_get_functiondef(p.oid) || "
                     "coalesce(p.proacl::text, '') || p.proowner, '|' ORDER BY p.oid::regprocedure::text COLLATE \"C\")) "
                     "FROM pg_proc p WHERE pronamespace = 'public'::regnamespace AND prokind = 'f'), "
                     "(SELECT md5(string_agg(t::text, '|' ORDER BY name)) FROM tfai_tool t), "
                     "to_regprocedure('public.tfai_ledger_names_period(text, date, boolean)') IS NOT NULL, "
                     "to_regprocedure('public.tfai_ledger_prints_date(text, date, boolean)') IS NOT NULL, "
                     "(SELECT count(*) FROM tfai_ledger_report)")[0]

    here = state()
    assert here[0] == 65 and (here[3], here[4]) == (True, False)
    texts = dict(i.sql("SELECT name, description FROM tfai_tool WHERE name IN ('ledger_report_import', 'extraction_submit')"))
    assert "a line above the rows that names its period" in texts["ledger_report_import"]
    back = []
    for _ in range(2):
        res = i.manage("migrate", "--database", "operator", "banking", "0024_rel_r1_upd", check=False)
        assert res.returncode == 0, res.stdout + res.stderr
        back.append(state())
        assert back[-1][0] == 38 and (back[-1][3], back[-1][4]) == (False, True) and back[-1][5] == here[5]
        assert back[-1][1] != here[1] and back[-1][2] != here[2]
        res = i.manage("migrate", "--database", "operator", "--noinput", check=False)
        assert res.returncode == 0, res.stdout + res.stderr
        i.accept_inbox()  # the forward step delivered the two functions again
        assert state() == here
    assert back[0] == back[1]
