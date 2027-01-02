"""REL-R1-NCK-001 and -002 (docs/design/TFAI_REL_R1_Review_Build_Note.md section 13): the corrections of the release check
TFAI-RR-REL-R1-009 (FSD 1.0 Part B FU-3, FU-17, FU-18; INT-002, INT-015, LED-002, LED-010, NFR-021).

Every cell of a total row says the same or leaves it open; a range above the rows needs two days that read one way, in their
order. Synthetic data only: the layouts are invented after the kinds they stand for."""
import datetime as dt
import itertools
import json

import pytest

from .test_rel_r1_fck import COLS, ar, gl, grand, one, outcome, tb
from .test_rel_r1_fix import X, Y, moved, no, stored
from .test_rel_r1_pdf import GL_HEAD, pdf, report
from .test_rel_r1_use import drive_world, first_use

A, B = one("A", "20.00"), one("B", "7.00")  # three rows each: opening, movement, closing
END, START = dt.date(2026, 3, 31), dt.date(2026, 3, 1)


@pytest.fixture(scope="module")
def fw(tmp_path_factory, bootstrapped):
    return drive_world(tmp_path_factory, "nck")


@pytest.fixture
def w(fw):
    return first_use(fw)


def book(cells, figure, *between):
    """A and B with a total row of these three cells (date, account, description) and the report's total."""
    return [[COLS, *A, *B, *between, [*cells, figure, "0.00", ""], grand("27.00")]]


# ---------------------------------------------------------------------------------------------- REL-R1-NCK-001
AGAINST = [  # (date, account, description): two of the cells do not agree
    ("Total A", "B", "Total"), ("Total", "B", "Total A"), ("Total A", "B", ""), ("Total A", "", "Total B"), ("Total B", "", "Total A"),
    ("Total A", "Total B", ""), ("Total A", "B", "Subtotal"), ("Subtotal A", "B", ""), ("", "B", "Subtotal A"), ("A", "B", "Total"),
    ("Total", "A", "B"), ("A total", "B", "Total"), ("Total for A", "B", "Total for B"), ("Total A", "B", "Page total"),
    ("Total B", "B", "Page total"), ("Total B", "B", "Grand total"), ("Section total", "B", "Total B"),
    ("Total Expenses", "", "Total Income"), ("Total Expenses", "B", "Total B"), ("Total Expenses", "", "Page total"),
    ("Page total", "", "Section total"), ("Total B carried forward", "B", ""), ("Subtotal", "", "Grand total"),
]


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.req("NFR-021")
@pytest.mark.parametrize("cells", AGAINST, ids=" | ".join)
def test_two_cells_of_a_total_that_do_not_agree_are_refused_at_any_figure(fw, w, cells):
    """The review's example is the first one; no figure of A, of B or of both makes the row right."""
    n = stored(w)
    for figure in ("7.00", "20.00", "27.00"):
        assert gl(fw, w, book(cells, figure)) == no("row 8"), figure
    assert stored(w) == n


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.parametrize("cells", [
    ("Total B", "B", "Total"), ("Total B", "B", ""), ("Total B", "", ""), ("", "", "Total B"), ("Total", "", "B"), ("B", "", "Total"),
    ("Total", "B", "Total B"), ("Total for B", "B", "Total B"), ("Subtotal B", "B", ""), ("Subtotal", "B", ""), ("", "Total B", "Total"),
    ("Total", "B", "3 entries"), ("Total", "B", "March 2026"),
], ids=" | ".join)
def test_the_cells_that_agree_on_an_account_are_checked_as_its_total(fw, w, cells):
    n = stored(w)
    for figure in ("20.00", "27.00"):
        assert gl(fw, w, book(cells, figure)) == no("row 8", "B"), figure
    assert stored(w) == n
    assert gl(fw, w, book(cells, "7.00")) == "RECORDED"


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.parametrize("cells", [
    ("Total Expenses", "B", "Total"), ("Expenses", "B", "Total"), ("Total", "B", "Expenses"), ("", "B", "Total Expenses"),
    ("Subtotal Expenses", "B", ""), ("Section", "B", "Total"), ("Section total", "", "Total Expenses"), ("Page", "", "Total"),
    ("Page total", "B", "Total"), ("Grand total", "B", "Total"), ("Running total", "", "Total"), ("Total", "", "Page total"),
], ids=" | ".join)
def test_the_cells_that_agree_on_more_than_an_account_are_never_checked_against_one(fw, w, cells):
    n = stored(w)
    for figure in ("7.00", "20.00"):
        assert gl(fw, w, book(cells, figure)) == no("row 8"), figure
    assert stored(w) == n
    assert gl(fw, w, book(cells, "27.00")) == "RECORDED"


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
def test_a_subtotal_in_the_date_cell_is_a_total_too(fw, w):
    """It was passed over: neither its words nor its figure were read."""
    acct = moved("B", "100.00", [X, Y], "115.00", ["Subtotal", "B", "", "20.00", "9.00", ""])
    assert gl(fw, w, [[COLS, *A, *acct]]) == no("row 8", "B")
    acct[-2][4] = "5.00"
    assert gl(fw, w, [[COLS, *A, *acct]]) == "RECORDED"


@pytest.mark.req("INT-015")
@pytest.mark.req("NFR-021")
def test_an_accounts_name_with_the_word_of_a_scope_or_in_two_cells_is_its_name(fw, w):
    for name, cells in (("Marketing Group", ("Marketing Group total", "Marketing Group", "")),
                        ("Marketing Group", ("", "", "Marketing Group total")),
                        ("Office Expenses", ("Total Office", "", "Expenses")), ("1000 Bank", ("Total Bank", "1000 Bank", "Total 1000"))):
        rows = [COLS, *A, *one(name, "7.00")]
        assert gl(fw, w, [[*rows, [*cells, "27.00", "0.00", ""], grand("27.00")]]) == no("row 8", name), cells
        assert gl(fw, w, [[*rows, [*cells, "7.00", "0.00", ""], grand("27.00")]]) == "RECORDED", cells


@pytest.mark.req("INT-015")
@pytest.mark.req("NFR-021")
def test_a_name_that_several_accounts_have_is_that_of_their_section(fw, w):
    rows = [COLS, *one("1000 Bank", "20.00"), *one("1010 Bank", "7.00")]
    assert gl(fw, w, [[*rows, ["", "", "Total Bank", "27.00", "0.00", ""], grand("27.00")]]) == "RECORDED"
    assert gl(fw, w, [[*rows, ["", "", "Total Bank", "20.00", "0.00", ""], grand("27.00")]]) == no("row 8")


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
def test_the_row_of_a_balance_names_no_other_account(fw, w):
    """The same contradiction in the rows that open and close an account."""
    n = stored(w)
    for row, cell in ((4, "Total A"), (4, "A"), (6, "Total A"), (6, "A"), (6, "A closing balance")):
        rows = [list(r) for r in [COLS, *A, *B, grand("27.00")]]
        rows[row][0] = cell
        assert gl(fw, w, [rows]) == ("E-LEDGER-BALANCE", f"row {row + 1}", "OPENING_AND_CLOSING", None), (row, cell)
    assert stored(w) == n
    rows = [list(r) for r in [COLS, *A, *B, grand("27.00")]]
    rows[4][0], rows[6][0] = "B", "Total B"
    assert gl(fw, w, [rows]) == "RECORDED"


MEANS = {  # what a cell says, written by hand: the accounts it can mean, its section, its scope, whether it has the word total
    "": (None, None, None, ""), "Total": (None, None, None, "T"), "Subtotal": (None, None, None, "S"),
    "3 entries": (None, None, None, ""), "March 2026": (None, None, None, ""), "CAD": (None, None, None, ""),
    "A": ("A", None, None, ""), "Total A": ("A", None, None, "T"), "Subtotal for A": ("A", None, None, "S"),
    "B": ("B", None, None, ""), "B total": ("B", None, None, "T"), "Sub-total: B": ("B", None, None, "S"),
    "Income": (None, "I", None, ""), "Total Income": (None, "I", None, "T"), "Total Expenses": (None, "E", None, "T"),
    "Page total": (None, None, "PAGE", "T"), "Section total": (None, None, "SECTION", "T"), "Report total": (None, None, "GRAND", "T"),
    "Total carried forward": (None, None, "RUNNING", "T"),
}


def meant(cells):
    """The rule in the words of the build note, on the meanings above and not on the words."""
    said = [MEANS[c] for c in cells]
    accounts, scopes = {s[0] for s in said if s[0]}, {s[2] for s in said if s[2]}
    names = {s[1] for s in said if s[1]}
    owned = any(s[0] and (s[3] or c != cells[1]) for c, s in zip(cells, said, strict=True))  # not the account's own cell
    if len(accounts) > 1 or len(scopes) > 1 or len(names) > 1 or owned and (names or scopes):  # section 14: a name outside
        return "OTHER", None
    if scopes:
        scope = scopes.pop()
        if names and scope != "SECTION" or scope == "GRAND" and any(s[3] == "S" for s in said):
            return "OTHER", None
        return scope, None
    if names:
        return "NAMED", None
    return "PLAIN" if any(s[3] == "T" for s in said) else "SUBTOTAL", accounts.pop() if accounts else None


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.req("NFR-021")
def test_every_combination_of_three_cells_means_what_the_rule_says(w):
    """Generated: every total row of the cells above in the date, the account and the description column."""
    rows = [c for c in itertools.product(MEANS, repeat=3) if any(MEANS[x][3] for x in c)]
    got = w["i"].sql("""SELECT c ->> 'kind', c ->> 'account' FROM (
        SELECT o, tfai_printed_total_claim(x, 2, x ->> 1, tfai_printed_total_index(ARRAY['A', 'B'])) c
          FROM jsonb_array_elements(%s::jsonb) WITH ORDINALITY q(x, o)) r ORDER BY o""", [json.dumps(rows)])
    wrong = [(c, g, meant(c)) for c, g in zip(rows, got, strict=True) if g != meant(c)]
    assert len(rows) > 5000 and not wrong, (len(wrong), wrong[:20])


@pytest.mark.req("INT-015")
@pytest.mark.req("NFR-021")
def test_the_cells_of_an_aging_or_trial_balance_total_agree_as_well(fw, w):
    head = ["party", "document", "current", "total"]
    rows = [head, ["A", "1", "20.00", "20.00"], ["B", "2", "7.00", "7.00"]]
    end = ["Total", "", "27.00", "27.00"]
    n = stored(w)
    for cells in (("Total B", "Total A"), ("Total B", "A"), ("Total B", "Page total"), ("Page total", "Section total")):
        for figure in ("7.00", "20.00", "27.00"):
            assert ar(fw, w, [[*rows, [*cells, figure, figure], end]]) == no("row 4"), (cells, figure)
    assert stored(w) == n
    assert ar(fw, w, [[*rows, ["Total B", "Total", "7.00", "7.00"], end]]) == "RECORDED"
    assert ar(fw, w, [[*rows, ["Total B", "", "7.00", "7.00"], ["Grand total", "Total", "27.00", "27.00"]]]) == "RECORDED"
    n = stored(w)
    tb_rows = [["account", "name", "debit", "credit"], ["1010", "Chequing", "50.00", ""], ["3000", "Equity", "", "50.00"]]
    for cells in (("Grand total", "Page total"), ("Section total", "Report total")):
        assert tb(fw, w, [[*tb_rows, [*cells, "50.00", "50.00"]]]) == no("row 4"), cells
    assert stored(w) == n
    assert tb(fw, w, [[*tb_rows, ["Total", "Grand total", "50.00", "50.00"]]]) == "RECORDED"


# ---------------------------------------------------------------------------------------------- REL-R1-NCK-002
BAD = ["2026-02-30 to 2026-03-31", "03/04/2026 to 2026-03-31", "03/04/2026 - March 31, 2026", "From 13/13/2026 to March 31, 2026",
       "February 30 to March 31, 2026", "For the period February 30, 2026 to March 31, 2026", "2026-13-01 through 2026-03-31",
       "31 April 2025 to 31 March 2026", "Period,03/04/2026,2026-03-31", "Between February 30 and March 31, 2026",
       "1/1/26 to 2026-03-31", "April 1, 2026 to March 31, 2026"]


@pytest.mark.req("LED-002")
@pytest.mark.req("INT-002")
@pytest.mark.parametrize("line", BAD)
def test_a_range_whose_first_date_is_no_day_settles_nothing(fw, w, line):
    """The review's examples are the first two. The dates 03/04 and 03/05 are in March or in April and May."""
    n = stored(w)
    for given, good in ((True, '"As of March 31, 2026"\n'), (False, "As of,2026-03-31\n")):
        for top in (f'"{line}"\n', f'{good}"{line}"\n', f'"{line}"\n{good}'):
            out = outcome(fw, w, top, given=given, days=("03/04/2026", "03/05/2026" if given else "03/06/2026"))
            assert out.get("code") == "E-INPUT", (top, given, out)
            assert not given or out["rule"] == "DATE_AMBIGUOUS", (top, out)
    assert stored(w) == n


@pytest.fixture(scope="module")
def names(fw):
    i = first_use(fw)["i"]

    def ask(day, end, lines):
        return [r[0] for r in i.sql("SELECT tfai_ledger_names_period(x, %s, %s) FROM unnest(%s::text[]) WITH ORDINALITY q(x, o) "
                                    "ORDER BY o", [day, end, lines])]
    return ask


@pytest.mark.req("INT-002")
@pytest.mark.req("NFR-021")
def test_every_range_needs_two_days_that_read_one_way_in_their_order(names):
    """Generated: every pair of the dates below, with the day each one is (None: none, or two), written by hand."""
    first = {"2026-01-01": dt.date(2026, 1, 1), "January 1, 2026": dt.date(2026, 1, 1), "1 Mar 2026": START, "2026-03-01": START,
             "01/15/2026": dt.date(2026, 1, 15), "December 1, 2025": dt.date(2025, 12, 1), "January 1": dt.date(2026, 1, 1),
             "April 1": dt.date(2025, 4, 1), "2026-04-01": dt.date(2026, 4, 1), "April 1, 2026": dt.date(2026, 4, 1),
             "2026-02-30": None, "February 30, 2026": None, "February 30": None, "30 Feb": None, "February 29": None, "2026-00-10": None,
             "03/04/2026": None, "13/13/2026": None, "31 Apr 2025": None, "1/1/26": None}
    last = {"2026-03-31": END, "March 31, 2026": END, "31 March 2026": END, "2026-04-30": dt.date(2026, 4, 30), "2026-02-30": None,
            "March 32, 2026": None, "03/04/2026": None}
    pairs = [(a, b, f"{p}{a}{s}{b}") for a, b, p, s in itertools.product(first, last, ("", "For the period ", "From "), (" to ", " - "))]
    good = "As of March 31, 2026"
    for form, alone in (("{0}", True), (good + "\n{0}", False), ("{0}\n" + good, False)):
        for (a, b, line), got in zip(pairs, names(END, True, [form.format(p[2]) for p in pairs]), strict=True):
            assert got is (first[a] is not None and last[b] == END and first[a] <= END), (line, alone)
    for (a, b, line), got in zip(pairs, names(START, False, [p[2] for p in pairs]), strict=True):
        assert got is (first[a] == START and last[b] is not None), line


@pytest.mark.req("INT-002")
@pytest.mark.req("LED-002")
def test_the_ranges_and_lines_that_were_right_still_settle(fw, w, names):
    lines = ["December 1 to March 31, 2026", "April 1, 2025 - March 31, 2026", "As of March 31, 2026\nPrinted 2026-02-30",
             "As of 2026-03-31\nPrinted on April 9, 2026", "To: 2026-03-31", "2026-03-31 to 2026-03-31"]
    assert names(END, True, lines) == [True] * len(lines)
    assert names(dt.date(2028, 2, 29), False, ["February 29 to March 31, 2028", "February 29 to January 31, 2029"]) == [True, True]
    assert names(dt.date(2029, 3, 31), True, ["February 29 to March 31, 2029"]) == [False]  # 2029 has no such day
    assert outcome(fw, w, '"December 1 to March 31, 2026"\n').get("ok") is True


# ---------------------------------------------------------------------------------------------- the migration
@pytest.mark.req("OPS-015")
def test_the_corrections_are_reversible_and_come_back_the_same(tmp_path_factory, bootstrapped):
    """44 -> 41 -> 44 with a reading imported: every function, privilege and tool text, and the rows."""
    fw = drive_world(tmp_path_factory, "nckrev")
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
                     "to_regprocedure('public.tfai_printed_total_claim(jsonb, int, text, jsonb)') IS NOT NULL, "
                     "to_regprocedure('public.tfai_printed_total_kind(text, text, jsonb, boolean)') IS NOT NULL, "
                     "(SELECT count(*) FROM tfai_ledger_report)")[0]

    here = state()
    assert here[0] == 82 and here[3:5] == (True, False)
    back = []
    for _ in range(2):
        res = i.manage("migrate", "--database", "operator", "banking", "0027_rel_r1_rck", check=False)
        assert res.returncode == 0, res.stdout + res.stderr
        back.append(state())
        assert back[-1][0] == 41 and back[-1][3:5] == (False, True) and back[-1][1] != here[1] and back[-1][2].items() <= here[2].items()  # later releases add tools
        assert back[-1][5] == here[5]
        res = i.manage("migrate", "--database", "operator", "--noinput", check=False)
        assert res.returncode == 0, res.stdout + res.stderr
        i.accept_inbox()  # the forward step delivered the two functions again
        assert state() == here
    assert back[0] == back[1]
