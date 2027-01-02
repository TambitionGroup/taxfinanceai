"""REL-R1-LBL-001 and -002, REL-R1-CLR-001 to -012, REL-R1-SNT-001 to -012 and REL-R1-FIN-001 to -004 (docs/design/
TFAI_REL_R1_Review_Build_Note.md sections 15 to 18): the corrections of the release checks TFAI-RR-REL-R1-011 to -014 (FSD 1.0 Part B FU-3, FU-17, FU-18; INT-015, CORE-007, LED-010, NFR-021).

What a total's label says beside its scope is compared, and no figure that a reading's undated row prints goes unchecked.
Synthetic data only: the layouts are invented after the kinds they stand for."""
import copy
import itertools
import json

import pytest

from .test_rel_r1_fck import COLS, ar, gl, grand, one, tb
from .test_rel_r1_fix import X, Y, moved, no, read, stored
from .test_rel_r1_nck import A, B, book
from .test_rel_r1_pdf import GL_HEAD, line, pdf, report, table
from .test_rel_r1_upd import TB_HEAD
from .test_rel_r1_use import arrive, drive_world, first_use

CARD = "2100 Card"


@pytest.fixture(scope="module")
def fw(tmp_path_factory, bootstrapped):
    return drive_world(tmp_path_factory, "lbl")


@pytest.fixture
def w(fw):
    return first_use(fw)


# ---------------------------------------------------------------------------------------------- REL-R1-LBL-002
@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.req("NFR-021")
def test_a_balance_change_prints_its_debits_and_credits_each_for_itself(fw, w):
    """The review's example: 30.00 less 15.00 is 15.00 too, but the entries are 20.00 and 5.00."""
    def change(label, dr, cr, bal="15.00"):
        return gl(fw, w, [[COLS, *A, *moved("B", "100.00", [X, Y], "115.00"), [label, "B", "", dr, cr, bal]]])

    n = stored(w)
    for label in ("Balance Change", "Net movement"):
        for dr, cr in (("30.00", "15.00"), ("120.00", "105.00"), ("5.00", "20.00"), ("20.00", ""), ("", "15.00"), ("0.00", "0.00")):
            assert change(label, dr, cr) == no("row 9"), (label, dr, cr)
    assert stored(w) == n
    for label in ("Balance Change", "Net movement"):
        for dr, cr in (("20.00", "5.00"), ("15.00", ""), ("15.00", "0.00"), ("", "")):
            assert change(label, dr, cr) == "RECORDED", (label, dr, cr)


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.req("NFR-021")
def test_a_figure_that_was_compared_with_nothing_is_refused(fw, w):
    """Found by the builder: each of these was recorded without a word."""
    base = [COLS, *A, *moved("B", "100.00", [X, Y], "115.00")]
    n = stored(w)
    for row in (["Total", "B", "", "20.00", "5.00", "999.00"], ["Total", "B", "", "", "", "999.00"], ["Total B", "", "", "", "", "999.00"],
                ["Grand total", "", "", "40.00", "5.00", "999.00"], ["Grand total", "", "", "", "", "999.00"],
                ["Section total Expenses", "", "", "", "", "999.00"], ["Page total", "", "", "40.00", "5.00", "999.00"],
                ["Closing balance", "", "", "", "", "999.00"], ["Total closing balance", "", "", "", "", "999.00"],
                ["Total closing balance", "", "", "40.00", "5.00", "999.00"], ["Opening balance", "", "", "", "", "999.00"],
                ["Total opening balance", "", "", "", "", "999.00"], ["Net movement opening balance", "", "", "", "", "999.00"],
                ["Closing balance", "B", "", "30.00", "15.00", "115.00"], ["Closing balance", "B", "", "999.00", "", "115.00"],
                ["Closing balance", "B", "", "", "115.00", "115.00"], ["Closing balance", "", "", "120.00", "5.00", "120.00"],
                ["Total for this account", "", "", "", "", "20.00"], ["Closing balance", "C", "", "", "", "115.00"]):
        got = gl(fw, w, [[*base, row]])
        assert got[:2] == ("E-LEDGER-BALANCE", "account C" if row[1] == "C" else "row 9"), (row, got)
    for dr, cr in (("999.00", ""), ("", "100.00"), ("130.00", "30.00")):
        rows = copy.deepcopy(base)
        rows[4][3:5] = dr, cr
        assert gl(fw, w, [rows]) == no("row 5"), (dr, cr)
    rows = copy.deepcopy(base)
    rows[4][3:6] = "130.00", "30.00", ""  # no balance beside them: which of the two is it?
    assert gl(fw, w, [rows]) == no("row 5")
    assert stored(w) == n


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
def test_the_same_figures_are_accepted_when_they_are_right(fw, w):
    base = [COLS, *A, *moved("B", "100.00", [X, Y], "115.00")]
    for row in (["Total", "B", "", "20.00", "5.00", "115.00"], ["Total", "B", "", "20.00", "5.00", "15.00"], ["Total B", "", "", "", "", "115.00"],
                ["Total", "", "", "", "", "15.00"], ["Grand total", "", "", "40.00", "5.00", "135.00"], ["Grand total", "", "", "40.00", "5.00", "35.00"],
                ["Grand total", "", "", "", "", "35.00"], ["Closing balance", "", "", "", "", "115.00"],
                ["Total closing balance", "", "", "", "", "135.00"], ["Closing balance", "B", "", "20.00", "5.00", "115.00"],
                ["Closing balance", "B", "", "120.00", "5.00", "115.00"], ["Closing balance", "B", "", "115.00", "", "115.00"],
                ["Closing balance", "", "", "115.00", "", ""], ["Net movement", "", "", "20.00", "5.00", ""]):
        assert gl(fw, w, [[*base, row]]) == "RECORDED", row
    for dr, cr in (("100.00", ""), ("0.00", "0.00")):
        rows = copy.deepcopy(base)
        rows[4][3:5] = dr, cr
        assert gl(fw, w, [rows]) == "RECORDED", (dr, cr)


# a report with every kind of row and a figure in every place where the kind may have one; the card shows what is owed
FULL = [[
    COLS, ["Opening balance", "B", "", "0.00", "0.00", "100.00"], ["2026-03-03", "B", "PAPER", "20.00", "", "120.00"],
    ["2026-03-04", "B", "CLIENT", "", "5.00", "115.00"], ["Total", "B", "", "20.00", "5.00", "15.00"],
    ["Closing balance", "B", "", "120.00", "5.00", "115.00"], ["Balance change", "B", "", "20.00", "5.00", "15.00"],
    ["Section total Assets", "", "", "20.00", "5.00", "15.00"], ["Page total", "", "", "20.00", "5.00", "15.00"],
], [
    ["Total brought forward", "", "", "20.00", "5.00", "15.00"], ["Opening balance", CARD, "", "", "50.00", "50.00"],
    ["2026-03-05", CARD, "FUEL", "", "30.00", "80.00"], ["2026-03-06", CARD, "PAYMENT", "10.00", "", "70.00"],
    ["Totals and ending balance", CARD, "", "10.00", "30.00", "70.00"], ["Net movement", "", "", "", "20.00", "20.00"],
    ["Closing balance", "", "", "", "70.00", "70.00"], ["Section total Cards", "", "", "10.00", "30.00", "-20.00"],
    ["Total closing balance", "", "", "", "", "45.00"], ["Grand total", "", "", "30.00", "35.00", "45.00"],
    ["Report total", "", "", "", "", "-5.00"],
]]
AMOUNT = [[
    ["date", "account", "description", "amount", "balance"], ["Opening balance", "B", "", "100.00", "100.00"],
    ["2026-03-03", "B", "PAPER", "20.00", "120.00"], ["2026-03-04", "B", "CLIENT", "-5.00", "115.00"], ["Total", "B", "", "15.00", "115.00"],
    ["Totals and ending balance", "B", "", "15.00", "115.00"], ["Balance change", "B", "", "15.00", "15.00"],
    ["Opening balance", CARD, "", "", "50.00"], ["2026-03-05", CARD, "FUEL", "-30.00", "80.00"],
    ["Closing balance", "B", "", "115.00", "115.00"], ["Closing balance", CARD, "", "", "80.00"], ["Grand total", "", "", "-15.00", "35.00"],
    ["Total closing balance", "", "", "35.00", "35.00"],
]]
AGING = [[["party", "current", "days_1_30", "total"], ["Client A", "10.00", "2.00", "12.00"], ["Client B", "", "5.00", "5.00"],
          ["Total Client B", "0.00", "5.00", "5.00"], ["Page total", "10.00", "7.00", "17.00"]],
         [["Total brought forward", "10.00", "7.00", "17.00"], ["Client C", "3.00", "1.00", "4.00"], ["Total all customers", "13.00", "8.00", "21.00"]]]
TRIAL = [[["account", "name", "debit", "credit"], ["1010", "Chequing", "50.00", ""], ["Section total", "", "50.00", "0.00"],
          ["3000", "Equity", "", "45.00"], ["Page total", "", "50.00", "45.00"]],
         [["Total brought forward", "", "50.00", "45.00"], ["4000", "Sales", "", "5.00"], ["Grand total", "", "50.00", "50.00"]]]

BANK, OBE = "1000 Bank", "3000 Opening Balance Equity"
BALANCE = [[  # totals that print a balance only, a balance carried over a page break, net movements with the word total
    COLS, ["", BANK, "Opening balance brought forward", "", "", "1500.00"], ["2026-03-02", BANK, "DEPOSIT", "300.00", "", "1800.00"],
    ["", BANK, "Total carried forward", "", "", "1800.00"], ["Page 1 of 2 total", "", "", "", "", "300.00"],
], [
    ["", BANK, "Total brought forward", "", "", "1800.00"], ["2026-03-05", BANK, "RENT", "", "450.00", "1350.00"],
    ["", BANK, "Total closing balance carried forward", "", "", "1350.00"], ["", BANK, "Total balance change", "", "150.00", "-150.00"],
    ["", BANK, "Total net movement", "300.00", "450.00", "-150.00"], ["", OBE, "Starting Balance", "", "", "1500.00"],
    ["2026-03-06", OBE, "ADJUSTMENT", "", "100.00", "1600.00"], ["", OBE, "Ending Balance", "", "", "1600.00"],
    ["Page 2 of 2 total", "", "", "", "", "-550.00"], ["Total ending balance all accounts", "", "", "", "", "-250.00"],
    ["Total net movement all accounts", "", "", "300.00", "550.00", "-250.00"],
]]


def changed(pages, columns):
    """Every report that differs in one printed figure, in both figures of debit and credit by the same amount, or in their sides."""
    def with_(p, r, cells):
        out = copy.deepcopy(pages)
        for c, value in cells.items():
            out[p][r][c] = value
        return out

    def plus(x, d):
        return f"{float(x) + d:.2f}"

    for p, r in ((p, r) for p, rows in enumerate(pages) for r in range(len(rows)) if (p, r) != (0, 0)):
        row = pages[p][r]
        for c in columns:
            if row[c]:
                yield (p, r, c), with_(p, r, {c: plus(row[c], 10)})
                if float(row[c]):
                    yield (p, r, c, "-"), with_(p, r, {c: plus(row[c], -2 * float(row[c]))})
        a, b = columns[:2]
        if row[a] and row[b] and not row[0].startswith("2026"):
            yield (p, r, "both"), with_(p, r, {a: plus(row[a], 10), b: plus(row[b], 10)})
            if row[a] != row[b] and pages is not AMOUNT:  # there the two are the movement and the balance, right either way
                yield (p, r, "sides"), with_(p, r, {a: row[b], b: row[a]})


def first_answer(fw, w, pages, head, tool, **args):
    """What the import answers before the user confirmed the values: a contradiction, or only that they are not confirmed."""

    rec = read(w, pdf(fw, w["co"], "report.pdf"), "LEDGER_EXPORT", head, table=table(pages))
    return w["i"].call(w["own"], tool, company_id=w["cid"], record_id=rec["record_id"], **args)["code"]


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.req("NFR-021")
@pytest.mark.parametrize("name", ["FULL", "AMOUNT", "BALANCE", "AGING", "TRIAL"])
def test_no_printed_figure_can_be_changed_unseen(fw, w, name):
    """Each figure of a report that is right, one after the other, ten more and with the other sign; debit and credit together."""

    pages, columns, head, tool, args = {
        "FULL": (FULL, (3, 4, 5), GL_HEAD, "ledger_report_import", {"kind": "GL_DETAIL"}),
        "AMOUNT": (AMOUNT, (3, 4), GL_HEAD, "ledger_report_import", {"kind": "GL_DETAIL"}),
        "BALANCE": (BALANCE, (3, 4, 5), GL_HEAD, "ledger_report_import", {"kind": "GL_DETAIL"}),
        "AGING": (AGING, (1, 2, 3), TB_HEAD, "ledger_report_import", {"kind": "AR_AGING"}),
        "TRIAL": (TRIAL, (2, 3), TB_HEAD, "trial_balance_import", {})}[name]
    assert first_answer(fw, w, pages, head, tool, **args) == "E-VALUE-UNCONFIRMED"
    unseen, n = [], 0
    for what, report_ in changed(pages, columns):
        n += 1
        if first_answer(fw, w, report_, head, tool, **args) not in ("E-LEDGER-BALANCE", "E-INPUT-AMOUNT", "E-INPUT"):
            unseen.append(what)
    assert n > 20 and unseen == []


# ---------------------------------------------------------------------------------------------- REL-R1-LBL-001
AGAINST = [  # the review's labels and their like: (date, description)
    ("Grand grand total", ""), ("Total carried forward brought forward", ""), ("Total brought forward carried forward", ""),
    ("Total carried forward to next page brought forward from last page", ""), ("Year to date total period to date", ""),
    ("YTD total for the period to date", ""), ("Total all customers all vendors", ""), ("Total all accounts all customers", ""),
    ("Total for this account this account", ""), ("Running total running", ""), ("Report total of the report", ""),
    ("Total b/f c/f", ""), ("Total brought forward to next page", ""), ("Total carried forward to previous page", ""),
    ("Total for all customers", ""), ("Total for all suppliers", ""),  # of a general ledger
    ("Total carried forward", "Brought forward"), ("Total brought forward", "Total carried forward"), ("Total c/f", "b/f"),
    ("Year to date total", "Period to date"), ("Period to date total", "Year to date total"), ("Total all customers", "All vendors"),
    ("Total all accounts", "all suppliers"),
    ("Total brought forward", ""), ("Total carried forward from previous page", ""),  # below the rows of its page
]


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.req("CORE-007")
@pytest.mark.req("NFR-021")
@pytest.mark.parametrize("label", AGAINST, ids=" | ".join)
def test_a_label_whose_words_do_not_agree_is_refused_at_any_figure(fw, w, label):
    was = stored(w)
    for figure in ("7.00", "20.00", "27.00"):
        assert gl(fw, w, book((label[0], "", label[1]), figure)) == no("row 8"), figure
    assert gl(fw, w, book((label[1], "", label[0]), "27.00")) == no("row 8")
    assert stored(w) == was


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.parametrize("label", [
    ("Grand total all accounts", ""), ("Overall report total", ""), ("Grand total", "All accounts"), ("Report total", "Grand total"),
    ("Final total of all pages", ""), ("General ledger grand total", ""), ("Running total carried forward", ""),
    ("Running total to date", ""), ("Cumulative total ytd", ""), ("Year to date total", "To date"), ("Total c/f", "Carried forward to next page"),
], ids=" | ".join)
def test_words_that_strengthen_each_other_are_still_checked_by_their_figure(fw, w, label):
    assert gl(fw, w, book((label[0], "", label[1]), "20.00")) == no("row 8")
    assert gl(fw, w, book((label[0], "", label[1]), "27.00")) == "RECORDED"


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
def test_forward_totals_stand_where_they_belong(fw, w):
    """The review's two pages: 20.00 brought forward to the second page, 27.00 carried forward from it."""
    def two(top, bottom, *after):
        return gl(fw, w, [[COLS, *A], [["Total brought forward", "", "", top, "0.00", ""], *B, [bottom, "", "", "27.00", "0.00", ""], *after],
                          [grand("30.00" if after else "27.00")]])

    assert two("20.00", "Total carried forward") == "RECORDED"
    assert two("27.00", "Total carried forward") == no("row 5")
    assert two("20.00", "Total brought forward") == no("row 9")
    assert two("20.00", "Total carried forward", *one("C", "3.00")) == no("row 11")  # the first entry below it on its page
    assert two("20.00", "Running total", *one("C", "3.00")) == "RECORDED"


@pytest.mark.req("INT-015")
@pytest.mark.req("NFR-021")
def test_an_aging_and_a_trial_balance_read_them_in_the_same_way(fw, w):
    head = ["party", "document", "current", "total"]
    rows = [head, ["A", "1", "20.00", "20.00"], ["Marketing Group", "2", "7.00", "7.00"]]
    end = ["Total", "", "27.00", "27.00"]
    tb_rows = [["account", "name", "debit", "credit"], ["1010", "Chequing", "50.00", ""], ["3000", "Equity", "", "50.00"]]
    both = [("Total carried forward brought forward", ""), ("Total carried forward", "Brought forward"), ("Total all suppliers", ""),
            ("Total brought forward", ""), ("Total year to date", "Period to date"), ("Total all accounts", "All vendors"), ("Grand total grand", "")]
    was = stored(w)
    for cells in both:
        assert ar(fw, w, [[*rows, [*cells, "27.00", "27.00"], end]]) == no("row 4"), cells
        assert tb(fw, w, [[*tb_rows, [*cells, "50.00", "50.00"], ["Total", "", "50.00", "50.00"]]]) == no("row 4"), cells
    assert tb(fw, w, [[*tb_rows, ["Total all customers", "", "50.00", "50.00"]]]) == no("row 4")
    assert stored(w) == was
    for label in ("Total all customers", "Total all accounts", "Total carried forward"):
        assert ar(fw, w, [[*rows, [label, "", "27.00", "27.00"], end]]) == "RECORDED", label
    for label in ("Total all accounts", "Total carried forward"):
        assert tb(fw, w, [[*tb_rows, [label, "", "50.00", "50.00"], ["Total", "", "50.00", "50.00"]]]) == "RECORDED", label


# every expression: its scope, what it says beside it, and the words that it may not share with another. Written by hand
SAY = {
    "grand": ("GRAND", {}, {"grand"}), "overall": ("GRAND", {}, {"overall"}), "final": ("GRAND", {}, {"final"}), "report": ("GRAND", {}, {"report"}),
    "ledger": ("GRAND", {}, {"ledger"}), "general ledger": ("GRAND", {}, {"ledger"}), "whole report": ("GRAND", {}, {"report"}),
    "all accounts": ("GRAND", {"pop": "ACCOUNTS"}, {"pop"}), "all customers": ("GRAND", {"pop": "CUSTOMERS"}, {"pop"}),
    "all suppliers": ("GRAND", {"pop": "SUPPLIERS"}, {"pop"}), "all vendors": ("GRAND", {"pop": "SUPPLIERS"}, {"pop"}),
    "all pages": ("GRAND", {}, {"parts"}), "all sections": ("GRAND", {}, {"parts"}), "all groups": ("GRAND", {}, {"parts"}),
    "carried forward": ("RUNNING", {"dir": "OUT"}, {"dir"}), "c/f": ("RUNNING", {"dir": "OUT"}, {"dir"}),
    "carried forward to next page": ("RUNNING", {"dir": "OUT"}, {"dir"}), "brought forward": ("RUNNING", {"dir": "IN"}, {"dir"}),
    "b/f": ("RUNNING", {"dir": "IN"}, {"dir"}), "brought forward from last page": ("RUNNING", {"dir": "IN"}, {"dir"}),
    "carried forward from previous page": ("RUNNING", {"dir": "IN"}, {"dir"}), "running": ("RUNNING", {}, {"run"}),
    "cumulative": ("RUNNING", {}, {"run"}), "to date": ("RUNNING", {}, {"span"}), "year to date": ("RUNNING", {"span": "YEAR"}, {"span"}),
    "ytd": ("RUNNING", {"span": "YEAR"}, {"span"}), "period to date": ("RUNNING", {"span": "PERIOD"}, {"span"}),
    "page": ("PAGE", {}, {"page"}), "section": ("SECTION", {}, {"section"}), "this account": (None, {"own": True}, {"own"}),
}


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.req("NFR-021")
def test_every_two_expressions_say_what_the_rule_says(w):
    """In one cell, in three positions, and in two cells."""
    def meant(a, b, one_cell):
        (s, x, u), (t, y, v) = SAY[a], SAY[b]
        if s != t or one_cell and u & v or any(x[k] != y[k] for k in x.keys() & y.keys()):
            return None
        return s, {**x, **y}

    pairs = list(itertools.product(SAY, repeat=2))
    cells = [(a, b, x) for a, b in pairs for x in (f"{a} total {b}", f"{a} {b} total", f"total {a} {b}")]
    got = w["i"].sql("SELECT tfai_printed_total_read(x) FROM unnest(%s::text[]) WITH ORDINALITY q(x, o) ORDER BY o", [[c[2] for c in cells]])
    wrong = []
    for (a, b, text), (read,) in zip(cells, got, strict=True):
        want = meant(a, b, True)
        have = read and (read.get("scope"), {k: v for k, v in read.items() if k not in ("total", "scope")})
        if (have or None) != want:
            wrong.append((text, read, want))
    assert len(cells) > 2500 and not wrong, (len(wrong), wrong[:20])
    rows = [[f"total {a}", "", b] for a, b in pairs]
    got = w["i"].sql("SELECT tfai_printed_total_claim(x, 2, '', '[]') FROM jsonb_array_elements(%s::jsonb) WITH ORDINALITY q(x, o) ORDER BY o",
                     [json.dumps(rows)])
    for (a, b), (claim,) in zip(pairs, got, strict=True):
        want = meant(a, b, False)
        want = {"kind": "OTHER"} if want is None else {"kind": "OWN"} if want[0] is None else {"kind": want[0], **want[1]}
        assert claim == want, (a, b)


# ---------------------------------------------------------------------------------------------- REL-R1-CLR-001 to -011
BASE = [COLS, *A, *moved("B", "100.00", [X, Y], "115.00")]  # rows 1 to 8; the opening of B is row 5, its closing row 8
CONTRARY = ["Total carried forward brought forward", "Grand total all customers all vendors", "Year to date total period to date"]


def instead(row, cells):
    """BASE with another row in the place of this one."""
    return [[*BASE[:row - 1], cells, *BASE[row:]]]


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.req("NFR-021")
def test_the_row_of_a_balance_is_read_like_that_of_a_total(fw, w):
    """REL-R1-CLR-001: the same labels, with the right balance."""
    n = stored(w)
    for label in CONTRARY:
        for cells in (["", "B", f"{label} opening balance", "", "", "100.00"], ["", "B", f"{label} opening balance", "100.00", "", "100.00"]):
            assert gl(fw, w, instead(5, cells)) == no("row 5"), cells
        assert gl(fw, w, instead(8, ["", "B", f"{label} ending balance", "", "", "115.00"])) == no("row 8"), label
        assert gl(fw, w, [[*BASE, [f"{label} closing balance", "B", "", "", "", "115.00"]]]) == no("row 9"), label
        assert gl(fw, w, [[*BASE, [f"{label} closing balance", "", "", "", "", "115.00"]]]) == no("row 9"), label
        assert gl(fw, w, [[["date", "account", "description", "amount", "balance"], ["", "B", "Opening balance", "", "100.00"],
                           ["2026-03-03", "B", "PAPER", "20.00", "120.00"], ["", "B", f"{label} ending balance", "20.00", "120.00"]]]) == no("row 4")
    for cells in (["Total carried forward ending balance", "B", "Brought forward"], ["Year to date total closing balance", "B", "Period to date total"],
                  ["Closing balance brought forward", "B", ""], ["Closing balance", "B", "b/f"], ["Closing balance grand total", "B", ""],
                  ["Page total closing balance", "B", ""], ["Section total closing balance", "B", ""], ["Total Expenses closing balance", "B", ""],
                  ["Closing balance", "B", "Net movement"], ["Closing balance, total of all accounts", "B", ""]):
        assert gl(fw, w, instead(8, [*cells, "", "", "115.00"])) == no("row 8"), cells
    for cells in (["Opening balance carried forward", "B", ""], ["Opening balance", "B", "c/f"], ["Report total opening balance", "B", ""],
                  ["Opening balance", "B", "Net movement"]):
        assert gl(fw, w, instead(5, [*cells, "", "", "100.00"])) == no("row 5"), cells
    assert stored(w) == n
    for cells in (["Opening balance brought forward", "B", ""], ["Opening balance", "B", "Brought forward from last page"], ["Total opening balance", "B", ""],
                  ["Opening balance", "B", "As in the general ledger, page 7"], ["Opening balance to date", "B", ""]):
        assert gl(fw, w, instead(5, [*cells, "", "", "100.00"])) == "RECORDED", cells
    for cells in (["Closing balance carried forward", "B", ""], ["Total B closing balance", "B", ""], ["Closing balance", "B", "To next page"],
                  ["Running total ending balance", "B", ""]):
        assert gl(fw, w, instead(8, [*cells, "", "", "115.00"])) == "RECORDED", cells
    assert gl(fw, w, [[*BASE, ["Ending balance", "", "carried forward", "", "", "115.00"]]]) == "RECORDED"


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.req("NFR-021")
def test_a_total_stands_where_it_says_whatever_it_prints(fw, w):
    """REL-R1-CLR-002 and -005: also with a balance alone, and by the number of its page."""
    n = stored(w)
    assert gl(fw, w, [[COLS, *A, *B, ["Total brought forward", "", "", "", "", "27.00"], grand("27.00")]]) == no("row 8")
    assert gl(fw, w, [[COLS, *A, ["Total carried forward", "", "", "", "", "20.00"], *B, grand("27.00")]]) == no("row 7")
    assert gl(fw, w, [[COLS, *A, ["Total brought forward", "", "", "", "", "20.00"]], [*B, grand("27.00")]]) == no("row 5")
    assert gl(fw, w, [[COLS, *A], [["Total carried forward", "", "", "20.00", "0.00", ""], *B, grand("27.00")]]) == no("row 7")

    def pages(one_, two, bal=False):
        figures = (["", "", "20.00"], ["", "", "7.00"]) if bal else (["20.00", "0.00", ""], ["7.00", "0.00", ""])
        return gl(fw, w, [[COLS, *A, [one_, "", "", *figures[0]]], [*B, [two, "", "", *figures[1]], grand("27.00")]])

    for bal in (False, True):
        for labels in (("Page 1 total", "Page 1 total"), ("Page 2 total", "Page 1 total"), ("Total page 9", "Total page 7"),
                       ("Page 1 of 2 total", "Page 2 of 3 total")):
            assert pages(*labels, bal) == no("row 9"), labels
        assert pages("Page 0 total", "Page 1 total", bal) == no("row 5")
    rows = ["party", "current", "total"], ["C", "20.00", "20.00"], ["D", "7.00", "7.00"]
    trial = ["account", "name", "debit", "credit"], ["1010", "Chequing", "50.00", ""], ["3000", "Equity", "", "50.00"]
    for one_, two, bad in (("Page 1 total", "Page 3 total", "row 5"), ("Total brought forward", "Page 2 total", "row 3")):
        assert ar(fw, w, [[*rows[:2], [one_, "20.00", "20.00"]], [rows[2], [two, "7.00", "7.00"], ["Total", "27.00", "27.00"]]]) == no(bad)
        assert tb(fw, w, [[*trial[:2], [one_, "", "50.00", ""]], [trial[2], [two, "", "", "50.00"], ["Total", "", "50.00", "50.00"]]]) == no(bad)
    assert stored(w) == n
    for labels in (("Page 1 total", "Page 2 total"), ("Page 1 of 2 total", "Page 2 of 2 total"), ("Page 11 total", "Page 12 total"), ("Page total", "Page total")):
        assert pages(*labels) == pages(*labels, True) == "RECORDED", labels


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.req("NFR-021")
def test_the_words_say_which_figure_the_balance_is(fw, w):
    """REL-R1-CLR-003: a movement is no closing balance, and the other way round, with the word total or without."""
    n = stored(w)
    for cells in (["Total balance change", "B", "", "", "", "115.00"], ["Net movement total", "B", "", "120.00", "5.00", "115.00"],
                  ["Net movement total", "B", "", "20.00", "5.00", "115.00"], ["Total net change", "B", "", "", "", "115.00"],
                  ["Total activity", "B", "", "120.00", "5.00", ""], ["Total balance change", "", "", "", "", "115.00"],
                  ["Total net movement all accounts", "", "", "", "", "135.00"], ["Total net movement all accounts", "", "", "140.00", "5.00", "135.00"],
                  ["Total ending balance all accounts", "", "", "", "", "35.00"], ["Total closing balance", "", "", "", "", "15.00"],
                  ["Total closing balance", "B", "", "", "", "15.00"], ["Total closing", "B", "", "", "", "15.00"],
                  ["Total closing balance", "", "", "40.00", "5.00", ""], ["Total balance change", "B", "", "", "15.00", "15.00"]):
        assert gl(fw, w, [[*BASE, cells]])[:2] == ("E-LEDGER-BALANCE", "row 9"), cells
    assert stored(w) == n
    for cells in (["Total balance change", "B", "", "15.00", "", "15.00"], ["Net movement total", "B", "", "20.00", "5.00", "15.00"],
                  ["Total balance change", "", "", "", "", "15.00"], ["Total activity", "B", "", "20.00", "5.00", ""],
                  ["Total net movement all accounts", "", "", "40.00", "5.00", "35.00"], ["Total net movement all accounts", "", "", "", "", "35.00"],
                  ["Total ending balance all accounts", "", "", "", "", "135.00"], ["Net movement and closing balance", "B", "", "20.00", "5.00", "115.00"],
                  ["Section total net movement Costs", "", "", "40.00", "5.00", "35.00"]):
        assert gl(fw, w, [[*BASE, cells, grand("40.00")[:4] + ["5.00", ""]]]) == "RECORDED", cells
    card = [COLS, *moved(CARD, "50.00", [("2026-03-05", "FUEL", "", "30.00", "80.00"), ("2026-03-06", "PAYMENT", "10.00", "", "70.00")], "70.00")]
    for figures, answer in ((("10.00", "30.00", "20.00"), "RECORDED"), (("", "20.00", "20.00"), "RECORDED"), (("", "", "20.00"), "RECORDED"),
                            (("10.00", "30.00", "70.00"), no("row 6")), (("20.00", "", "20.00"), no("row 6"))):  # an account in credit
        assert gl(fw, w, [[*card, ["Total net movement", CARD, "", *figures]]]) == answer, figures


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.req("NFR-021")
@pytest.mark.parametrize("label", [
    "Total CAD USD", "Page 3 of 2 total", "Page 0 total", "Year to date total for the period", "Total carry forward bring forward", "Total c/d b/d",
    "Total cfwd bfwd", "Total all debtors all creditors", "Total this year this month", "Total for the quarter and the year", "Total all", "Total year to",
    "Total to", "Total forward", "Grand total all", "Grand total USD", "Total USD"])
def test_a_label_that_cannot_be_true_or_is_cut_off_is_refused(fw, w, label):
    """REL-R1-CLR-004 to -006, in every kind of report: the figure is that of the rows."""
    n = stored(w)
    assert gl(fw, w, book((label, "", ""), "27.00")) == gl(fw, w, book(("", "", label), "27.00")) == no("row 8")
    rows = [["party", "current", "total"], ["C", "20.00", "20.00"], ["D", "7.00", "7.00"], [label, "27.00", "27.00"], ["Total", "27.00", "27.00"]]
    got = ar(fw, w, [rows])  # "Year to date total" does not begin like a total there: a party, whose figures then count twice
    assert got == no("row 5" if label.startswith("Year") else "row 4")
    trial = [["account", "name", "debit", "credit"], ["1010", "Chequing", "50.00", ""], ["3000", "Equity", "", "50.00"],
             [label, "", "50.00", "50.00"], ["Total", "", "50.00", "50.00"]]
    assert tb(fw, w, [trial])[0] == "E-LEDGER-BALANCE"
    assert stored(w) == n


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
def test_what_two_cells_say_of_time_and_money_agrees_too(fw, w):
    n = stored(w)
    for cells in (("Year to date total", "", "Period total"), ("Total for the month", "", "Year"), ("Total CAD", "", "USD"), ("Total", "", "USD"),
                  ("Page 1 total", "", "Page 2"), ("Page 1 of 2 total", "", "Page 1 of 3")):
        assert gl(fw, w, book(cells, "27.00")) == no("row 8"), cells
    assert stored(w) == n
    for cells in (("Total for the period", "", ""), ("Total for the year", "", "2026"), ("Grand total CAD", "", ""), ("Total CAD", "", "March 2026"),
                  ("Total", "", "for the month of March"), ("Total c/d", "", ""), ("Total for", "", "the period")):
        assert gl(fw, w, book(cells, "27.00")) == "RECORDED", cells


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
def test_right_reports_that_the_first_correction_refused(fw, w):
    """REL-R1-CLR-009 to -011."""
    quiet = [COLS, ["", "B", "Opening balance", "", "", "100.00"], ["", "B", "Closing balance", "", "", "100.00"]]
    assert gl(fw, w, [[*quiet, ["Grand total", "", "", "0.00", "0.00", "100.00"]]]) == "RECORDED"
    assert gl(fw, w, [[*quiet, ["Grand total", "", "", "0.00", "0.00", "90.00"]]]) == no("row 4")
    assert gl(fw, w, [[*quiet, *A, ["Grand total", "", "", "20.00", "0.00", "-80.00"]]]) == "RECORDED"  # the side of B is not known
    assert gl(fw, w, [[*quiet, *A, ["Grand total", "", "", "20.00", "0.00", "100.00"]]]) == no("row 7")
    # an account without its closing balance is told so, and not that its total is wrong
    assert gl(fw, w, [[COLS, ["", "B", "Opening balance", "", "", "100.00"], [X[0], "B", *X[1:]], ["", "B", "Total for B", "20.00", "", "120.00"]]]) == (
        "E-LEDGER-BALANCE", "account B", "OPENING_AND_CLOSING", None)
    caption = "Difference between starting and ending balances"
    for cells in ([caption, "B", "Balance Change"], ["Balance Change", "B", caption], [f"Balance Change: {caption}", "B", ""], [caption, "", ""]):
        assert gl(fw, w, [[*BASE, [*cells, "20.00", "5.00", "15.00"]]]) == "RECORDED", cells
        assert gl(fw, w, [[*BASE, [*cells, "20.00", "5.00", "115.00"]]]) == no("row 9"), cells
    # an account of this name, in the rows and as the heading of a section
    rows = [COLS, *A, *moved(OBE, "0.00", [("2026-03-01", "ADJUSTMENT", "", "100.00", "100.00")], "100.00")]
    assert gl(fw, w, [rows]) == gl(fw, w, [[*rows, ["", "", f"Total {OBE}", "0.00", "100.00", "100.00"]]]) == "RECORDED"
    assert gl(fw, w, [[*rows, ["", "", f"Total {OBE}", "0.00", "90.00", ""]]]) == no("row 8", OBE)


# ---------------------------------------------------------------------------------------------- REL-R1-SNT
AMOUNTS = [["date", "account", "description", "amount", "balance"], ["", "B", "Opening balance", "", "100.00"],
           ["2026-03-03", "B", "PAPER", "20.00", "120.00"], ["2026-03-04", "B", "CLIENT", "-5.00", "115.00"], ["", "B", "Closing balance", "", "115.00"]]


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.req("NFR-021")
def test_a_closing_balance_that_speaks_of_a_movement_prints_that_movement(fw, w):
    """REL-R1-SNT-001: with the right balance; debit and credit were compared with nothing."""
    n = stored(w)
    for cells in (["", "B", "Total net movement and closing balance"], ["", "B", "Totals and ending balance / balance change"],
                  ["Net change", "B", "Total ending balance"], ["", "B", "Total activity and ending balance"], ["", "B", "Total closing balance net change"],
                  ["", "", "Total net movement closing balance B"], ["", "B", "Net movement and closing balance"]):
        for rows, at in ((BASE, 9), (BASE[:-1], 8)):  # beside its closing row, and instead of it
            for dr, cr in (("999.00", "888.00"), ("20.00", "999.00"), ("", "999.00"), ("120.00", "5.00"), ("30.00", "15.00"), ("115.00", "")):
                got = gl(fw, w, [[*rows, [*cells, dr, cr, "115.00"]]])  # without its name in the cell it is not the closing row of B
                assert got == ("E-LEDGER-BALANCE", "account B", "OPENING_AND_CLOSING", None) if at == 8 and not cells[1] else got == no(f"row {at}"), (
                    cells, dr, cr, at, got)
        assert gl(fw, w, [[*BASE, [*cells, "20.00", "5.00", "999.00"]]]) != "RECORDED", cells
    assert stored(w) == n
    for cells in (["", "B", "Total net movement and closing balance"], ["", "B", "Net movement and closing balance"]):
        for dr, cr in (("20.00", "5.00"), ("15.00", "")):
            assert gl(fw, w, [[*BASE, [*cells, dr, cr, "115.00"]]]) == "RECORDED", (cells, dr, cr)


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.req("NFR-021")
def test_the_label_of_a_balance_does_not_contradict_itself(fw, w):
    """REL-R1-SNT-002: without the word total, at the right balance."""
    n = stored(w)
    for words in ("CAD USD", "this year this month", "for the year for the month", "page 3 of 2", "page 0", "page 1 page 2", "previous next page"):
        for cells in ([f"Closing balance {words}", "B", ""], ["Closing balance", "B", words]):
            assert gl(fw, w, instead(8, [*cells, "", "", "115.00"])) == no("row 8"), cells
        assert gl(fw, w, instead(5, [f"Opening balance {words}", "B", "", "", "", "100.00"])) == no("row 5"), words
    assert stored(w) == n
    for words in ("CAD", "for the month", "as at March 31, 2026", "period 3 of the year 2026", "for the three month period ended March 31, 2026", "page 2 of 3"):
        assert gl(fw, w, instead(8, [f"Closing balance {words}", "B", "", "", "", "115.00"])) == "RECORDED", words
    assert gl(fw, w, instead(5, ["Opening balance", "B", "from the prior period", "", "", "100.00"])) == "RECORDED"


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
def test_right_reports_that_the_second_correction_refused(fw, w):
    """REL-R1-SNT-003 to -009 and -012: each at its right figure, and refused at a wrong one."""
    for label in ("Total for the three month period ended March 31, 2026", "Total for the 3-month period", "Total for the month period",
                  "Total for period 3 of the year 2026", "Total all transactions", "Total of all transactions", "Total all the accounts"):
        assert gl(fw, w, book((label, "", ""), "27.00")) == "RECORDED", label
        assert gl(fw, w, book((label, "", ""), "28.00")) == no("row 8"), label
    for label, dr in (("Totals and ending balance", "40.00"), ("Grand totals and ending balance", "40.00")):
        assert gl(fw, w, [[*BASE, ["", "", label, dr, "5.00", ""]]]) == "RECORDED", label
        assert gl(fw, w, [[*BASE, ["", "", label, dr, "6.00", ""]]]) == no("row 9"), label
        assert gl(fw, w, [[*BASE, ["", "", label, dr, "5.00", "999.00"]]]) == no("row 9"), label
    for label in ("Totals and ending balance", "Total closing balance"):
        assert gl(fw, w, [[*AMOUNTS, ["", "", label, "15.00", "115.00"]]]) == "RECORDED", label
        for figures in (("16.00", "115.00"), ("15.00", "116.00"), ("115.00", "15.00")):
            assert gl(fw, w, [[*AMOUNTS, ["", "", label, *figures]]]) != "RECORDED", (label, figures)
    card = [COLS, *moved(CARD, "50.00", [("2026-03-05", "FUEL", "", "30.00", "80.00"), ("2026-03-06", "PAYMENT", "10.00", "", "70.00")], "70.00")]
    for label in ("Grand total", "Report total", "Total ending balance all accounts"):  # the report of one account in credit
        assert gl(fw, w, [[*card, ["", "", label, "", "", "70.00"]]]) == "RECORDED", label
        assert gl(fw, w, [[*card, ["", "", label, "", "", "80.00"]]]) == no("row 6"), label
    first = [COLS, ["", "B", "Opening balance", "", "", "100.00"], [X[0], "B", *X[1:]]]
    for name in ("", "B"):  # an account's balance carried over a page break, without and with its name
        for out, into, answer in (("120.00", "120.00", "RECORDED"), ("121.00", "120.00", no("row 4")), ("120.00", "121.00", no("row 5"))):
            pages = [[*first, ["", name, "Total carried forward", "", "", out]],
                     [["", name, "Total brought forward", "", "", into], [Y[0], "B", *Y[1:]], ["", "B", "Closing balance", "", "", "115.00"]]]
            assert gl(fw, w, pages) == answer, (name, out, into)
    for label in ("Current Period Change", "Net Change", "Period Change"):
        for cells in (["", "B", label], [label, "", ""]):
            assert gl(fw, w, [[*BASE, [*cells, "20.00", "5.00", "15.00"]]]) == "RECORDED", cells
            for figures in (("30.00", "15.00", "15.00"), ("20.00", "5.00", "16.00"), ("999.00", "", "")):
                assert gl(fw, w, [[*BASE, [*cells, *figures]]]) == no("row 9"), (cells, figures)


# ---------------------------------------------------------------------------------------------- REL-R1-FIN
FV = "4900 Net change in fair value"
NAMES = (FV, "7100 Period change adjustments", "3200 Accumulated net change", "Net movement reserve", "Activity fees")


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.req("NFR-021")
def test_a_running_total_below_all_accounts_is_that_of_the_report(fw, w):
    """REL-R1-FIN-001: it was compared with the last account, whose balance a wrong report prints most easily."""
    n = stored(w)
    for label in ("Total year to date", "Year to date total", "Total carried forward", "Running total", "Cumulative total"):
        for figures in (("40.00", "5.00", "115.00"), ("", "", "115.00")):
            for cells in (["", "", label], [label, "", ""]):
                assert gl(fw, w, [[*BASE, [*cells, *figures]]]) == no("row 9"), (cells, figures)
        assert gl(fw, w, [BASE, [["", "", label, "", "", "115.00"]]]) == no("row 9"), label  # on a page of its own
        assert gl(fw, w, [[*AMOUNTS[:1], ["", "A", "Opening balance", "", "0.00"], ["2026-03-03", "A", "PAPER", "30.00", "30.00"],
                           ["", "A", "Closing balance", "", "30.00"], *AMOUNTS[1:], ["", "", label, "45.00", "115.00"]]]) == no("row 9"), label
    assert stored(w) == n
    for figures in (("40.00", "5.00", "135.00"), ("40.00", "5.00", "35.00"), ("", "", "135.00")):
        assert gl(fw, w, [[*BASE, ["", "", "Total year to date", *figures]]]) == "RECORDED", figures
    # the page breaks between the last entry and the closing balance of an account
    for out, answer in (("120.00", "RECORDED"), ("121.00", no("row 4"))):
        pages = [[COLS, ["", "B", "Opening balance", "", "", "100.00"], [X[0], "B", *X[1:]], ["", "", "Total carried forward", "", "", out]],
                 [["", "B", "Closing balance", "", "", "120.00"]]]
        assert gl(fw, w, pages) == answer, out


@pytest.mark.req("LED-001")
@pytest.mark.req("LED-010")
def test_the_heading_of_an_account_is_not_read_as_a_balance_change(fw, w):
    """REL-R1-FIN-002: the entries of the account were stored under the account above it."""
    head = ["date", "description", "debit", "credit"]
    args = dict(kind="GL_DETAIL", columns={c: c for c in head}, account_sections=True, as_of="2026-03-31")

    def imported(rows):
        sid = arrive(fw, w["co"], "\n".join(line(r) for r in [head, *rows]) + "\n", "ledger.csv")
        out = w["i"].call(w["own"], "ledger_report_import", company_id=w["cid"], source_id=sid, **args)
        return out["code"] + " " + out["field"] if out.get("ok") is not True else w["i"].sql(
            "SELECT account_code, description FROM tfai_ledger_detail_line WHERE report_id = %s ORDER BY line_no", [out["report_id"]])

    for name in NAMES[:3]:
        own = [[name, "", "", ""], ["2026-03-03", "ADJ", "", "5.00"]]
        assert imported([["1000 Chequing", "", "", ""], *own]) == [(name, "ADJ")]
        above = [["1000 Chequing", "", "", ""], ["2026-03-02", "DEPOSIT", "10.00", ""]]
        assert imported([*above, *own]) == "E-MAP-INVALID row 4"  # the section above is not closed
        assert imported([*above, ["Total for 1000 Chequing", "", "10.00", ""], *own, [f"Total for {name}", "", "", "5.00"]]) == [
            ("1000 Chequing", "DEPOSIT"), (name, "ADJ")]
        assert imported([*own, [f"Total for {name}", "", "", "5.00"], ["Net change", "", "", "5.00"], *above]) == [
            (name, "ADJ"), ("1000 Chequing", "DEPOSIT")]
    # an entry that lost its date is still refused (REL-R1-FIN-004)
    rows = [["1000 Chequing", "", "", ""], ["2026-03-02", "DEPOSIT", "10.00", ""], ["", "Net change order 5", "50.00", ""]]
    assert imported(rows) == "E-INPUT row 4"


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.req("NFR-021")
@pytest.mark.parametrize("name", NAMES)
def test_an_account_may_have_the_words_of_a_balance_change_in_its_name(fw, w, name):
    """REL-R1-FIN-003: such a reading was refused, and no other reading of the same document could be accepted."""
    rows = [COLS, *A, *moved(name, "100.00", [("2026-03-03", "ADJ", "20.00", "", "120.00")], "120.00")]
    assert gl(fw, w, [rows]) == "RECORDED"
    for cells in (["", name, "Total"], ["", "", f"Total {name}"], [f"Total for {name}", "", ""]):
        assert gl(fw, w, [[*rows, [*cells, "20.00", "0.00", "120.00"], grand("40.00")]]) == "RECORDED", cells
        assert gl(fw, w, [[*rows, [*cells, "20.00", "0.00", "999.00"], grand("40.00")]])[1] == "row 8", cells
        assert gl(fw, w, [[*rows, [*cells, "21.00", "0.00", "120.00"], grand("40.00")]])[1] == "row 8", cells
    for figures, answer in ((("20.00", "0.00", "20.00"), "RECORDED"), (("20.00", "0.00", "120.00"), no("row 8"))):
        assert gl(fw, w, [[*rows, ["", name, "Net change", *figures]]]) == answer, figures  # the balance change of this account
    one_ = [COLS, ["", "B", "Opening balance - net change in fair value", "", "", "100.00"], [X[0], "B", *X[1:]],
            ["", "B", "Closing balance", "", "", "120.00"]]
    assert gl(fw, w, [one_]) == "RECORDED"


# ---------------------------------------------------------------------------------------------- the migration
@pytest.mark.req("OPS-015")
def test_the_corrections_are_reversible_and_come_back_the_same(tmp_path_factory, bootstrapped):
    """44 -> 43 -> 44 with a reading imported: every function, privilege and tool text, and the rows."""
    fw = drive_world(tmp_path_factory, "lblrev")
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
                     "to_regprocedure('public.tfai_ledger_figure_doubt(jsonb,jsonb,jsonb,jsonb,jsonb,boolean,integer,jsonb,jsonb)') IS NOT NULL, "
                     "(SELECT count(*) FROM tfai_ledger_report)")[0]

    here = state()
    assert here[0] == 82 and here[3] is True
    back = []
    for _ in range(2):
        res = i.manage("migrate", "--database", "operator", "banking", "0029_rel_r1_tck", check=False)
        assert res.returncode == 0, res.stdout + res.stderr
        back.append(state())
        assert back[-1][0] == 43 and back[-1][3] is False and back[-1][1] != here[1] and back[-1][2].items() <= here[2].items()  # later releases add tools
        assert back[-1][4] == here[4]
        res = i.manage("migrate", "--database", "operator", "--noinput", check=False)
        assert res.returncode == 0, res.stdout + res.stderr
        i.accept_inbox()  # the forward step delivered the two functions again
        assert state() == here
    assert back[0] == back[1]
