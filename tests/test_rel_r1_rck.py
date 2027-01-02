"""REL-R1-RCK-001 and -002 (docs/design/TFAI_REL_R1_Review_Build_Note.md section 12): the corrections of the release check
TFAI-RR-REL-R1-008 (FSD 1.0 Part B FU-3, FU-17, FU-18; INT-002, INT-015, LED-002, LED-010, NFR-021).

What a total row says comes before the account of its row; a line above the rows names the period only when it says nothing
else that could be a date. Synthetic data only: the layouts are invented after the kinds they stand for."""
import datetime as dt
import itertools

import pytest

from .test_rel_r1_fck import COLS, gl, grand, one, outcome
from .test_rel_r1_fix import X, Y, moved, no, stored, total
from .test_rel_r1_pdf import GL_HEAD, pdf, report
from .test_rel_r1_upd import CA
from .test_rel_r1_use import drive_world, first_use

A, B, C = one("A", "20.00"), one("B", "7.00"), one("C", "3.00")  # three rows each: opening, movement, closing


@pytest.fixture(scope="module")
def fw(tmp_path_factory, bootstrapped):
    return drive_world(tmp_path_factory, "rck")


@pytest.fixture
def w(fw):
    return first_use(fw)


def labelled(acct, label, amount):
    return ["", acct, label, amount, "0.00", ""]


# ---------------------------------------------------------------------------------------------- REL-R1-RCK-001
@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.req("NFR-021")
@pytest.mark.parametrize("label", ["Page total", "Total for page 1", "Section total", "Group total", "Total carried forward",
                                   "Running total", "Total to date", "Grand total", "Report total", "Total Expenses",
                                   "Expenses total"])
def test_the_words_of_a_total_come_before_the_account_of_its_row(fw, w, label):
    """The review's example: the row of a page's total also holds the account B; 7.00 is the sum of B, 27.00 that of the page."""
    n = stored(w)
    assert gl(fw, w, [[COLS, *A, *B, labelled("B", label, "7.00"), grand("27.00")]]) == no("row 8")
    assert stored(w) == n
    assert gl(fw, w, [[COLS, *A, *B, labelled("B", label, "27.00"), grand("27.00")]]) == "RECORDED"


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.parametrize("label", ["Total", "Totals", "Subtotal", "Total for B", "Total B", "B total", "Total for this account",
                                   "Totals and Ending Balance"])
def test_a_total_whose_words_leave_it_open_is_that_of_the_account_in_its_row(fw, w, label):
    n = stored(w)
    end = [["", "B", label, "7.00", "0.00", ""], grand("27.00")]
    wrong = [["", "B", label, "27.00", "0.00", ""], grand("27.00")]
    if "Ending" in label:  # its own closing balance as well
        end[0][5], wrong[0][5] = "7.00", "7.00"
        assert gl(fw, w, [[COLS, *A, *B[:-1], *wrong]]) == no("row 7", "B")
        assert gl(fw, w, [[COLS, *A, *B[:-1], *end]]) == "RECORDED"
        return
    assert gl(fw, w, [[COLS, *A, *B, *wrong]]) == no("row 8", "B")
    assert stored(w) == n
    assert gl(fw, w, [[COLS, *A, *B, *end]]) == "RECORDED"


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
def test_a_running_total_without_an_account_is_that_of_every_row_above_it(fw, w):
    for label in ("Total carried forward", "Running total", "Total to date"):
        assert gl(fw, w, [[COLS, *A, *B, labelled("", label, "7.00"), grand("27.00")]]) == no("row 8"), label
        assert gl(fw, w, [[COLS, *A, *B, labelled("", label, "27.00"), grand("27.00")]]) == "RECORDED", label


@pytest.mark.req("INT-015")
@pytest.mark.req("NFR-021")
def test_a_page_total_with_an_account_in_its_row_is_the_sum_of_its_page(fw, w):
    def book(second):
        return [[COLS, *A, labelled("A", "Page total", "20.00")], [*B, *C, labelled("C", "Page total", second)], [grand("30.00")]]

    assert gl(fw, w, book("3.00")) == no("row 12")    # that of C
    assert gl(fw, w, book("30.00")) == no("row 12")   # every row to date
    assert gl(fw, w, book("10.00")) == "RECORDED"


@pytest.mark.req("INT-015")
@pytest.mark.req("NFR-021")
def test_two_cells_that_say_different_things_are_refused(fw, w):
    n = stored(w)
    for acct, label in itertools.product(("Page total", "Grand total"), ("Section total", "Running total")):
        assert gl(fw, w, [[COLS, *A, *B, labelled(acct, label, "27.00"), grand("27.00")]]) == no("row 8"), (acct, label)
    for figure in ("20.00", "7.00", "27.00"):  # the total of A in the row of B
        assert gl(fw, w, [[COLS, *A, *B, labelled("B", "Total A", figure), grand("27.00")]]) == no("row 8"), figure
    assert stored(w) == n
    assert gl(fw, w, [[COLS, *A, *B, labelled("Page total", "Total", "27.00"), grand("27.00")]]) == "RECORDED"


@pytest.mark.req("INT-015")
@pytest.mark.req("NFR-021")
def test_the_words_in_the_date_cell_of_a_total_count_as_well(fw, w):
    """The same row with its words at the left, where the entries have their date."""
    def book(label, figure):
        return [[COLS, *A, *B, [label, "B", "", figure, "0.00", ""], grand("27.00")]]

    for label in ("Page total", "Section total", "Running total", "Grand total"):
        assert gl(fw, w, book(label, "7.00")) == no("row 8"), label
        assert gl(fw, w, book(label, "27.00")) == "RECORDED", label
    assert gl(fw, w, book("Total", "27.00")) == no("row 8", "B")
    assert gl(fw, w, book("Total", "7.00")) == "RECORDED"


@pytest.mark.req("INT-015")
@pytest.mark.req("NFR-021")
def test_a_name_is_that_of_the_account_only_when_it_is_the_same_name(w):
    def names(text, account):
        return w["i"].sql("SELECT tfai_printed_total_names(%s, %s)", [text, account])[0][0]

    for text, account in (("Total Bank", "1000 Bank"), ("Total for 1000", "1000 Bank"), ("Total 1000 Bank", "1000"),
                          ("Total for 1000 - Bank", "1000 Bank"), ("TOTAL OFFICE EXPENSES", "Office Expenses")):
        assert names(text, account) is True, (text, account)
    for text, account in (("Total Expenses", "Office Expenses"), ("Total Bank and Cash", "Bank"), ("Total 1010 Bank", "1000 Bank"),
                          ("Total 1010", "1000"), ("Total", "Bank"), ("", ""), ("Total Bank", "1000")):
        assert names(text, account) is False, (text, account)


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
def test_a_total_with_a_part_of_an_accounts_name_is_a_sections(fw, w):
    office = one("Office Expenses", "7.00")
    for acct in ("Office Expenses", ""):
        def book(figure, label="Total Expenses"):
            return [[COLS, *A, *office, labelled(acct, label, figure), grand("27.00")]]  # noqa: B023
        assert gl(fw, w, book("7.00")) == no("row 8"), acct
        assert gl(fw, w, book("27.00")) == "RECORDED", acct
        assert gl(fw, w, book("7.00", "Total Office Expenses")) == "RECORDED", acct


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
def test_an_account_whose_name_sounds_like_a_part_of_the_report_keeps_its_total(fw, w):
    for name in ("Marketing Group", "Expense Section", "Page"):
        acct = one(name, "7.00")
        assert gl(fw, w, [[COLS, *A, *acct, labelled(name, "Total", "7.00"), grand("27.00")]]) == "RECORDED", name
        assert gl(fw, w, [[COLS, *A, *acct, labelled(name, "Total", "27.00"), grand("27.00")]]) == no("row 8", name), name


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
def test_a_subtotal_inside_an_account_still_counts_its_own_rows(fw, w):
    acct = moved("B", "100.00", [X, Y], "115.00", total("B", "20.00", "5.00", "Subtotal"))
    assert gl(fw, w, [[COLS, *A, *acct]]) == "RECORDED"


# ---------------------------------------------------------------------------------------------- REL-R1-RCK-002
APRIL = [  # the period ends on April 30; March 31 is the day of printing
    "As of April 30, 2026 (printed March 31, 2026)", "As of 04/30/2026 printed 2026-03-31",
    "As of April 30, 2026, generated March 31, 2026", "For the period January 1 to April 30, 2026 run on March 31, 2026",
    "As of 2026-04-30 | Printed 2026-03-31", "Printed March 31, 2026 - as of April 30, 2026",
    "January 1, 2026 to April 30, 2026 - March 31, 2026", "Period ending April 30, 2026; report date March 31, 2026",
    "As of April 30, 2026 March 31, 2026", "April 30, 2026 (March 31, 2026)", "As of 30 April (printed 31 March 2026)",
    "Fiscal 2025, as of March 31, 2026", "Q2 as of March 31, 2026",
]


@pytest.mark.req("LED-002")
@pytest.mark.req("INT-002")
@pytest.mark.parametrize("given", [True, False], ids=["called", "printed"])
@pytest.mark.parametrize("line", APRIL)
def test_a_line_with_another_date_settles_nothing(fw, w, line, given):
    """The review's example: the dates 03/04 and 03/05 are in March or in April and May."""
    n = stored(w)
    good = '"As of March 31, 2026"\n' if given else "As of,2026-03-31\n"
    for top in (f'"{line}"\n', f'{good}"{line}"\n', f'"{line}"\n{good}'):
        out = outcome(fw, w, top, given=given)
        assert out.get("code") == "E-INPUT", (top, out)
        assert not given or out["rule"] == "DATE_AMBIGUOUS", (top, out)
    assert stored(w) == n


@pytest.mark.req("LED-002")
@pytest.mark.req("INT-002")
def test_a_line_with_another_date_does_not_settle_the_start(fw, w):
    april = dict(form=CA, first="2026-04-01", last="2026-04-30", days=("03/04/2026", "02/04/2026"))
    n = stored(w)
    for line in ("From April 1, 2026 (from March 1, 2026)", "Printed April 1, 2026, from March 1, 2026",
                 "From 1 April 2026 printed 2 May 2026", "April 1, 2026 - March 1, 2026 to April 30, 2026",
                 "Report date April 1, 2026 period from 2026-03-01"):
        for top in (f'"{line}"\nTo,2026-04-30\n', f'From,2026-04-01\nTo,2026-04-30\n"{line}"\n'):
            out = outcome(fw, w, top, **april)
            assert out.get("rule") == "DATE_AMBIGUOUS", (top, out)
    assert stored(w) == n
    assert outcome(fw, w, "From,2026-04-01\nTo,2026-04-30\n", **april).get("ok") is True


@pytest.fixture(scope="module")
def names(fw):
    i = first_use(fw)["i"]

    def ask(day, end, *lines):
        return i.sql("SELECT tfai_ledger_names_period(%s, %s, %s)", ["\n".join(lines), day, end])[0][0]
    return ask


END, START = dt.date(2026, 3, 31), dt.date(2026, 3, 1)


@pytest.mark.req("INT-002")
@pytest.mark.req("NFR-021")
def test_the_lines_that_settle_a_period(names):
    for line in ("As of March 31, 2026", "As at 31 March 2026", "To: 2026-03-31", "Period ending 2026-03-31",
                 "For the period ended March 31, 2026", "For the year ended March 31, 2026", "January 1 - March 31, 2026",
                 "For the period from January 1, 2026 to March 31, 2026", "Period,2026-03-01,2026-03-31",
                 "Between March 1 and March 31, 2026", "2026-03-01 to 2026-03-31"):
        assert names(END, True, line) is True, line
    for line in ("From March 1, 2026", "Period from 2026-03-01", "Start date: 1 March 2026", "March 1 - March 31, 2026",
                 "Period,2026-03-01,2026-03-31", "1 March 2026 to 31 March 2026"):
        assert names(START, False, line) is True, line


@pytest.mark.req("INT-002")
@pytest.mark.req("NFR-021")
def test_the_day_of_printing_never_settles_a_period(names):
    for word, date in itertools.product(("Printed", "Generated on", "Created", "Prepared by A. Synthetic on", "Exported", "Report date:",
                                         "Run date:", "Printed at"),
                                        ("March 31, 2026", "31 March 2026", "2026-03-31", "03/31/2026")):
        line = f"{word} {date}"
        assert names(END, True, line) is False, line
        assert names(END, True, "As of March 31, 2026", line) is True, line        # and does no harm
        assert names(END, True, "As of 2026-03-31", line + " 10:15 a.m.") is True, line
        for joined in (f"As of April 30, 2026 {line}", f"{line} as of April 30, 2026", f"January 1 to April 30, 2026, {line}",
                       f"As of March 31, 2026 {line}"):
            assert names(END, True, joined) is False, joined
            assert names(END, True, "As of March 31, 2026", joined) is False, joined


@pytest.mark.req("INT-002")
@pytest.mark.req("NFR-021")
def test_every_pair_of_lines_agrees_or_settles_nothing(names):
    """Generated: every way to write an end or a range, for the right month and for another one."""
    def ways(first, last):
        a, b = first, last
        long, short = (lambda d: f"{d:%B} {d.day}, {d.year}"), (lambda d: f"{d.day} {d:%b} {d.year}")
        dates = [long(b), short(b), b.isoformat(), f"{b:%m/%d/%Y}", f"{b:%d/%m/%Y}", f"{b:%B %Y}"]
        yield from (f"{label} {d}" for label in ("As of", "Period ending", "Through", "For the month ended") for d in dates)
        yield from (f"{p}{x}{s}{y}" for p in ("", "For the period ", "From ") for s in (" to ", " - ", " through ")
                    for x, y in ((long(a), long(b)), (short(a), short(b)), (a.isoformat(), b.isoformat()), (f"{a:%B} {a.day}", long(b))))

    right = list(ways(START, END))
    for line in right:
        assert names(END, True, "As of March 31, 2026", line) is True, line
    for line in ways(START, dt.date(2026, 4, 30)):
        assert names(END, True, line) is False, line
        assert names(END, True, "As of March 31, 2026", line) is False, line
        assert names(END, True, line, "As of March 31, 2026") is False, line


@pytest.mark.req("INT-002")
@pytest.mark.req("NFR-021")
def test_a_printed_day_reads_one_way_only_or_not_at_all(w):
    def day(text, last=True):
        return w["i"].sql("SELECT tfai_ledger_printed_day(%s, %s)", [text, last])[0][0]

    for text in ("march 31 2026", "31 mar 2026", "mar. 31st 2026", "2026-03-31", "2026/3/31", "03/31/2026", "31.03.2026", "march 2026"):
        assert day(text) == END, text
    assert day("march 2026", False) == START and day("feb 2028") == dt.date(2028, 2, 29)
    assert day("04/04/2026") == dt.date(2026, 4, 4)
    for text in ("03/04/2026", "04/30/26", "march 31", "february 30 2026", "2026-13-01", "13/13/2026", "maybe 3 2026x", "202-03-31", ""):
        assert day(text) is None, text


# ---------------------------------------------------------------------------------------------- the migration
@pytest.mark.req("OPS-015")
def test_the_corrections_are_reversible_and_come_back_the_same(tmp_path_factory, bootstrapped):
    """44 -> 40 -> 44 with a reading imported: every function, privilege and tool text, and the rows."""
    fw = drive_world(tmp_path_factory, "rckrev")
    w = first_use(fw)
    i = w["i"]
    report(w, pdf(fw, w["co"], "gl.pdf"), [[COLS, *A, grand("20.00")]], GL_HEAD, "GL_DETAIL")

    def state():
        return i.sql("SELECT (SELECT schema_head FROM tfai_instance), (SELECT md5(string_agg(pg_get_functiondef(p.oid) || "
                     "coalesce(p.proacl::text, '') || p.proowner, '|' ORDER BY p.oid::regprocedure::text COLLATE \"C\")) "
                     "FROM pg_proc p WHERE pronamespace = 'public'::regnamespace AND prokind = 'f'), "
                     "(SELECT jsonb_object_agg(name, md5((to_jsonb(t) - '{types,client_use,params,allowed_to,while_suspended}'::text[])::text)) FROM tfai_tool t "  # columns of later versions; params: every tool got its list with TFAI-DEC-NEXT-002
                     "WHERE name NOT IN ('company_setup_request', 'settings_submit', 'extraction_submit', 'extraction_verify', 'settings_change_list') "
                     "AND name NOT IN ('fiscal_period_list', 'worklist', 'company_create', 'inbox_decide', 'line_classify', 'cpa_adjustment_record', 'settings_get', 'coa_map_get', 'coa_gifi_set', 'decision_list', 'proposal_get', 'proposal_list', 'statement_import') "  # texts of the next version, steps 3, 4 and 7
                     "AND name NOT LIKE 'task%%' AND name <> 'skill_draft'), "  # texts that WP-07 and WP-10 changed
                     "to_regprocedure('public.tfai_printed_total_names(text, text)') IS NOT NULL, "
                     "(SELECT count(*) FROM tfai_ledger_report)")[0]

    here = state()
    assert here[0] == 82 and here[3] is True
    back = []
    for _ in range(2):
        res = i.manage("migrate", "--database", "operator", "banking", "0026_rel_r1_fck", check=False)
        assert res.returncode == 0, res.stdout + res.stderr
        back.append(state())
        assert back[-1][0] == 40 and back[-1][3] is False and back[-1][1] != here[1] and back[-1][2].items() <= here[2].items()  # later releases add tools
        assert back[-1][4] == here[4]
        res = i.manage("migrate", "--database", "operator", "--noinput", check=False)
        assert res.returncode == 0, res.stdout + res.stderr
        i.accept_inbox()  # the forward step delivered the two functions again
        assert state() == here
    assert back[0] == back[1]
