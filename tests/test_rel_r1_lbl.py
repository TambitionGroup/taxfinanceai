"""REL-R1-LBL-001 and -002 (docs/design/TFAI_REL_R1_Review_Build_Note.md section 15): the corrections of the release check
TFAI-RR-REL-R1-011 (FSD 1.0 Part B FU-3, FU-17, FU-18; INT-015, CORE-007, LED-010, NFR-021).

What a total's label says beside its scope is compared, and no figure that a reading's undated row prints goes unchecked.
Synthetic data only: the layouts are invented after the kinds they stand for."""
import copy
import itertools
import json

import pytest

from .test_rel_r1_fck import COLS, ar, gl, grand, one, tb
from .test_rel_r1_fix import X, Y, moved, no, read, stored
from .test_rel_r1_nck import A, B, book
from .test_rel_r1_pdf import GL_HEAD, pdf, report, table
from .test_rel_r1_upd import TB_HEAD
from .test_rel_r1_use import drive_world, first_use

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
         [["Total carried forward", "", "50.00", "45.00"], ["4000", "Sales", "", "5.00"], ["Grand total", "", "50.00", "50.00"]]]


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
@pytest.mark.parametrize("name", ["FULL", "AMOUNT", "AGING", "TRIAL"])
def test_no_printed_figure_can_be_changed_unseen(fw, w, name):
    """Each figure of a report that is right, one after the other, ten more and with the other sign; debit and credit together."""

    pages, columns, head, tool, args = {
        "FULL": (FULL, (3, 4, 5), GL_HEAD, "ledger_report_import", {"kind": "GL_DETAIL"}),
        "AMOUNT": (AMOUNT, (3, 4), GL_HEAD, "ledger_report_import", {"kind": "GL_DETAIL"}),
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
                     "(SELECT md5(string_agg(t::text, '|' ORDER BY name)) FROM tfai_tool t), "
                     "to_regprocedure('public.tfai_ledger_figure_doubt(jsonb,jsonb,jsonb,jsonb,jsonb,boolean,integer,jsonb)') IS NOT NULL, "
                     "(SELECT count(*) FROM tfai_ledger_report)")[0]

    here = state()
    assert here[0] == 44 and here[3] is True
    back = []
    for _ in range(2):
        res = i.manage("migrate", "--database", "operator", "banking", "0029_rel_r1_tck", check=False)
        assert res.returncode == 0, res.stdout + res.stderr
        back.append(state())
        assert back[-1][0] == 43 and back[-1][3] is False and back[-1][1] != here[1] and back[-1][2] == here[2]
        assert back[-1][4] == here[4]
        res = i.manage("migrate", "--database", "operator", "--noinput", check=False)
        assert res.returncode == 0, res.stdout + res.stderr
        assert state() == here
    assert back[0] == back[1]
