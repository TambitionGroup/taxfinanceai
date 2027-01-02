"""REL-R1-TCK-001 (docs/design/TFAI_REL_R1_Review_Build_Note.md section 14): the correction of the release check
TFAI-RR-REL-R1-010 (FSD 1.0 Part B FU-3, FU-17, FU-18; INT-015, CORE-007, LED-010, NFR-021).

The label of a total row is accepted only when every word of it is read and its cells agree; else the row is refused, whatever
its figure. Synthetic data only: the layouts are invented after the kinds they stand for."""
import itertools
import json

import pytest

from .test_rel_r1_fck import COLS, ar, gl, grand, one, tb
from .test_rel_r1_fix import X, Y, moved, no, stored
from .test_rel_r1_nck import A, B, book
from .test_rel_r1_pdf import GL_HEAD, pdf, report
from .test_rel_r1_use import drive_world, first_use


@pytest.fixture(scope="module")
def fw(tmp_path_factory, bootstrapped):
    return drive_world(tmp_path_factory, "tck")


@pytest.fixture
def w(fw):
    return first_use(fw)


# ---------------------------------------------------------------------------------------------- the review's examples
SPLIT = [  # two cells
    ("Section total Expenses", "", "Section total Income"), ("Section total Income", "", "Section total Expenses"),
    ("Section total Expenses", "B", "Section total Income"), ("Total Expenses", "", "Section total Income"),
    ("Section Expenses total", "", "Total for section Income"), ("Section total Expenses", "", "Income"),
    ("Section 3 total", "", "Section 4 total"), ("Page 1 total", "", "Page 2 total"), ("Page 1", "", "Page 2 total"),
    ("Page total", "", "Expenses"), ("Page total", "", "B"), ("Grand total", "", "Income"), ("Total Expenses", "", "B"),
    ("Total for this account", "", "Page total"), ("Total for this account", "", "Total Expenses"),
    ("Total March 2026", "", "April 2026"), ("Total 2025", "", "Total 2026"), ("Total CAD", "", "Total USD"),
    ("Section total", "", "Grand total"), ("Total", "Income", "Expenses"),
]
WITHIN = [  # one cell
    "Grand total Page total", "Page total Grand total", "Page total / Grand total", "Section total Page total", "Grand total section",
    "Running total Section total", "Page total c/f", "Page total carried forward", "Grand subtotal", "Report page total",
    "Section total Expenses, Section total Income", "Total Expenses Total Income", "Expenses total Income", "Total A Total B",
    "Total Subtotal", "Page total Expenses", "Grand total Expenses", "Total Expenses carried forward", "Page 1 total page 2",
    "Total for all pages of section Income", "Total for pages 1 to 2", "Total previous page", "Total excluding A", "Total before adjustments",
    "Total A and B", "Section total A", "Total B this page", "Total for this account and page", "Section group total",
]


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.req("CORE-007")
@pytest.mark.req("NFR-021")
@pytest.mark.parametrize("cells", SPLIT + [(x, "", "") for x in WITHIN] + [("", "", x) for x in WITHIN], ids=" | ".join)
def test_a_label_that_contradicts_itself_or_is_not_read_is_refused_at_any_figure(fw, w, cells):
    """A is 20.00, B is 7.00 and the report 27.00: none of them makes the row right."""
    was = stored(w)
    for figure in ("7.00", "20.00", "27.00"):
        assert gl(fw, w, book(cells, figure)) == no("row 8"), figure
    assert stored(w) == was


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.parametrize("cells", [
    ("Section total Expenses", "", "Section total Expenses"), ("Section total Expenses", "", "Total Expenses"),
    ("Section", "", "Total Expenses"), ("Section total", "", "Expenses"), ("Total for section Expenses", "B", "Expenses total"),
    ("Section 3 total", "", "Section 3"), ("Section total Expenses", "B", "March 2026"), ("Total for the category Expenses", "", ""),
    ("Page 1 total", "", "Page total"), ("Page 1 of 1 total", "B", "Total"), ("Grand total", "", "Report total"),
    ("Grand total 2026", "", "March 2026"), ("General ledger total", "", ""), ("Total for all accounts", "", "3 entries"),
    ("Total carried forward to next page", "", ""), ("Year to date total", "", ""), ("Total debits and credits", "", ""),
], ids=" | ".join)
def test_labels_that_are_read_and_agree_are_still_checked_by_their_figure(fw, w, cells):
    was = stored(w)
    assert gl(fw, w, book(cells, "20.00")) == no("row 8")
    assert stored(w) == was
    assert gl(fw, w, book(cells, "27.00")) == "RECORDED"


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
def test_the_total_of_this_account_is_that_of_the_account_above_it(fw, w):
    """The sum of both accounts passed as "this account"."""
    for cells in (("Total for this account", "", ""), ("", "", "Account total")):
        assert gl(fw, w, book(cells, "27.00")) == no("row 8"), cells
        assert gl(fw, w, book(cells, "20.00")) == no("row 8"), cells
        assert gl(fw, w, book(cells, "7.00")) == "RECORDED", cells
    assert gl(fw, w, book(("Total for this account", "B", ""), "27.00")) == no("row 8", "B")
    assert gl(fw, w, book(("Total for this account", "B", ""), "7.00")) == "RECORDED"


@pytest.mark.req("INT-015")
@pytest.mark.req("NFR-021")
def test_an_accounts_own_name_may_hold_any_of_these_words(fw, w):
    for name, cells in (("Marketing Group", ("Marketing Group total", "", "")), ("Marketing Group", ("Total Marketing", "", "Group")),
                        ("Group Insurance", ("", "", "Total Group Insurance")), ("Final Goods", ("Total for Final Goods", "", "")),
                        ("Page Rentals", ("Page Rentals total", "Page Rentals", "Total")), ("Loss carried forward", ("Total Loss carried forward", "", "")),
                        ("Total Wine", ("Total for Total Wine", "", "")), ("Costs before tax", ("Total Costs before tax", "", ""))):
        rows = [COLS, *A, *one(name, "7.00")]
        for figure in ("20.00", "27.00"):
            assert gl(fw, w, [[*rows, [*cells, figure, "0.00", ""], grand("27.00")]]) == no("row 8", name), (cells, figure)
        assert gl(fw, w, [[*rows, [*cells, "7.00", "0.00", ""], grand("27.00")]]) == "RECORDED", cells


@pytest.mark.req("INT-015")
@pytest.mark.req("NFR-021")
def test_the_totals_of_an_aging_and_a_trial_balance_are_read_in_the_same_way(fw, w):
    head = ["party", "document", "current", "total"]
    rows = [head, ["A", "1", "20.00", "20.00"], ["Marketing Group", "2", "7.00", "7.00"]]
    end = ["Total", "", "27.00", "27.00"]
    tb_rows = [["account", "name", "debit", "credit"], ["1010", "Chequing", "50.00", ""], ["3000", "Equity", "", "50.00"]]
    pairs = [("Section total Expenses", "Section total Income"), ("Section total Income", "Section total Expenses"),
             ("Page 1 total", "Page 2"), ("Page total", "Income"), ("Total for this account", "")]
    pairs += [(x, "") for x in ("Grand total Page total", "Page total Grand total", "Section total Page total", "Page total c/f",
                                "Grand subtotal", "Page total Expenses", "Page 1 total page 2")]
    was = stored(w)
    for cells in pairs:
        for figure in ("7.00", "20.00", "27.00"):
            assert ar(fw, w, [[*rows, [*cells, figure, figure], end]]) == no("row 4"), (cells, figure)
        for figure in ("50.00", "20.00"):
            assert tb(fw, w, [[*tb_rows, [*cells, figure, figure], ["Total", "", "50.00", "50.00"]]]) == no("row 4"), (cells, figure)
    assert stored(w) == was
    assert ar(fw, w, [[*rows, ["Total Marketing Group", "", "7.00", "7.00"], end]]) == "RECORDED"
    assert ar(fw, w, [[*rows, ["Section total Expenses", "Expenses", "27.00", "27.00"], end]]) == "RECORDED"
    assert tb(fw, w, [[*tb_rows, ["Section total Expenses", "Expenses", "50.00", "50.00"], ["Grand total", "Total", "50.00", "50.00"]]]) == "RECORDED"


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.req("NFR-021")
def test_a_balance_change_is_that_of_its_account(fw, w):
    """The row was passed over: 999.00 was recorded without a word. B moves from 100.00 to 115.00."""
    def change(label, acct="B", debit="", credit="", balance="", at=None):
        rows = [COLS, *A, *moved("B", "100.00", [X, Y], "115.00")]
        rows.insert(at or len(rows), [label, acct, "", debit, credit, balance])
        return gl(fw, w, [rows])

    n = stored(w)
    for wrong in ({"balance": "999.00"}, {"balance": "115.00"}, {"debit": "20.00"}, {"debit": "20.00", "credit": "4.00"}, {"credit": "15.00"},
                  {"debit": "15.00", "balance": "14.00"}, {"balance": "0.00"}):
        for label in ("Balance Change", "Net movement"):
            for acct in ("B", ""):
                assert change(label, acct, **wrong) == no("row 9"), (label, acct, wrong)
    for label, acct in (("Net movement for section Expenses", ""), ("Balance change Expenses", "B"), ("Net movement A", "B"),
                        ("Net movement", "C"), ("Balance change of this page", "")):
        assert change(label, acct, balance="15.00") == no("row 9"), (label, acct)
    assert stored(w) == n
    assert change("Net movement", "B", debit="999.00", at=7) == no("row 8")  # above the closing balance
    for right in ({"balance": "15.00"}, {"debit": "15.00"}, {"debit": "20.00", "credit": "5.00"}, {"debit": "15.00", "balance": "15.00"}, {}):
        for label in ("Balance Change", "Net movement for the period", "Net movement for this account", "Net movement of B"):
            assert change(label, "B", **right) == "RECORDED", (label, right)
    assert change("Net movement", "", balance="15.00") == "RECORDED"


# ---------------------------------------------------------------------------------------------- the forms, one by one
FORMS = {  # a cell: its total, scope, page, name; None: not understood. Written by hand
    "Total": ("TOTAL", None, None, None), "SUB-TOTAL": ("SUBTOTAL", None, None, None), "Totals and Ending Balance": ("TOTAL", None, None, None),
    "Total (CAD)": ("TOTAL", None, None, None), "Net total": ("TOTAL", None, None, None), "Total (continued)": ("TOTAL", None, None, None),
    "Page 3 of 4 total": ("TOTAL", "PAGE", "3", None), "Total on this page": ("TOTAL", "PAGE", None, None), "Page": (None, "PAGE", None, None),
    "Page no. 7 subtotal": ("SUBTOTAL", "PAGE", "7", None), "Total of the whole report": ("TOTAL", "GRAND", None, None),
    "Total for all customers": ("TOTAL", "GRAND", None, None), "Grand Total as at March 31, 2026": ("TOTAL", "GRAND", None, None),
    "Balance b/f total": ("TOTAL", "RUNNING", None, None), "Total to date": ("TOTAL", "RUNNING", None, None),
    "Total brought forward from previous page": ("TOTAL", "RUNNING", None, None), "Group sub-total": ("SUBTOTAL", "SECTION", None, None),
    "Section 3 total": ("TOTAL", "SECTION", None, "3"), "Total Class A shares": ("TOTAL", "SECTION", None, "a shares"),
    "Total Cost of sales": ("TOTAL", None, None, "cost sales"), "Total 2025": ("TOTAL", None, None, "2025"), "Expenses": (None, None, None, "expenses"),
    "": (None,) * 4, "3 entries": (None,) * 4, "March 2026": (None,) * 4, "CAD": (None,) * 4,
    "Total total": None, "Total Subtotal": None, "Page total 3 Expenses": None, "Total page 1 and page 2": None, "Total next page": None,
    "Section total for this account": None, "Totals by category and type": None, "Total less returns": None, "Not a total": None,
    "Expenses total Income": None, "Grand total of section": None, "Total categories": None, "Running total Expenses": None,
}


@pytest.mark.req("INT-015")
@pytest.mark.req("NFR-021")
def test_a_cell_is_read_completely_or_not_at_all(w):
    got = dict(w["i"].sql("SELECT x, tfai_printed_total_read(x) FROM unnest(%s::text[]) x", [list(FORMS)]))
    for text, want in FORMS.items():
        read = got[text]
        assert (None if read is None else tuple(read.get(k) for k in ("total", "scope", "page", "name"))) == want, text
    assert w["i"].sql("SELECT tfai_printed_total_read('Total for this account'), tfai_printed_total_read('Account total')") == [
        ({"total": "TOTAL", "own": True},) * 2]


# ---------------------------------------------------------------------------------------------- generated
SCOPES = {"Page": "PAGE", "Section": "SECTION", "Grand": "GRAND", "Running": "RUNNING"}


def cells():
    """Every label of up to two scopes, a name and the word total, with its meaning: (accounts, name, scope, total) or None. The
    meaning comes from the parts that the label is made of, never from its text."""
    out = {"": ("", "", "", "")}
    for scope, name in itertools.product(("", *SCOPES), ("", "A", "B", "Expenses", "Income")):
        kind = SCOPES.get(scope, "")
        bad = scope and name in ("A", "B") or name and kind in ("PAGE", "GRAND", "RUNNING")
        mean = None if bad else (name if name in ("A", "B") else "", name if name not in ("A", "B") else "", kind)
        for word, total in (("total", "T"), ("subtotal", "S"))[:2 if name in ("", "Expenses") else 1]:
            out[f"{scope} {word} {name}".strip()] = mean and (*mean, total)
            if scope and name:
                out[f"{scope} {name} {word}"] = mean and (*mean, total)
        if scope == "" or name == "":
            out[f"{scope} {name}".strip()] = mean and (*mean, "")
    for one_, two in itertools.permutations(SCOPES, 2):
        out[f"{one_} total {two} total"] = None
        out[f"{one_} {two} total"] = None
    for one_, two in itertools.permutations(("A", "B", "Expenses", "Income"), 2):
        out[f"Total {one_} total {two}"] = None
    return out


def meant(row, known, meanings):
    """The rule of the build note: row (date, account, description), known: B is in the account column (and may stand twice)."""
    said = [meanings[c] for k, c in enumerate(row) if not (known and (k == 1 or c == "B"))]
    if None in said:
        return "OTHER", None
    accounts, names, scopes = ({s[k] for s in said if s[k]} for k in range(3))
    label = bool(accounts)
    if known:
        accounts = accounts | {"B"}
    if len(accounts) > 1 or len(names) > 1 or len(scopes) > 1 or label and (names or scopes):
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
def test_every_pair_of_generated_labels_means_what_the_rule_says(w):
    """Every two of the labels above in the date and the description column, without an account and in the row of B."""
    mean = cells()
    rows = [(a, acct, d) for a, d in itertools.product(mean, repeat=2) for acct in ("", "B") if "total" in (a + d).lower()]
    got = w["i"].sql("""SELECT c ->> 'kind', c ->> 'account' FROM (
        SELECT o, tfai_printed_total_claim(x, 2, x ->> 1, tfai_printed_total_index(ARRAY['A', 'B'])) c
          FROM jsonb_array_elements(%s::jsonb) WITH ORDINALITY q(x, o)) r ORDER BY o""", [json.dumps(rows)])
    wrong = [(c, g, meant(c, c[1] == "B", mean)) for c, g in zip(rows, got, strict=True) if g != meant(c, c[1] == "B", mean)]
    assert len(rows) > 9000 and not wrong, (len(rows), len(wrong), wrong[:20])


@pytest.mark.req("INT-015")
@pytest.mark.req("NFR-021")
def test_no_word_beside_a_scope_is_passed_over(w):
    """Any word that the forms do not know, before or after a page's, a running or the report's total."""
    words = ["Income", "A", "xyz", "Total", "subtotal", "section", "adjusted", "draft", "north", "Überschuss", "pages", "wages", "7a", "eur"]
    labels = [f for s in ("Page", "Grand", "Running") for x in words for f in (f"{s} total {x}", f"{x} {s} total", f"{s} {x} total")]
    kinds = w["i"].sql("SELECT x, tfai_printed_total_claim(jsonb_build_array(x, '', ''), 2, '', tfai_printed_total_index(ARRAY['A', 'B'])) "
                       "->> 'kind' FROM unnest(%s::text[]) x", [labels])
    assert len(kinds) == len(labels) and [k for k in kinds if k[1] != "OTHER"] == []


# ---------------------------------------------------------------------------------------------- the migration
@pytest.mark.req("OPS-015")
def test_the_correction_is_reversible_and_comes_back_the_same(tmp_path_factory, bootstrapped):
    """44 -> 42 -> 44 with a reading imported: every function, privilege and tool text, and the rows."""
    fw = drive_world(tmp_path_factory, "tckrev")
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
                     "to_regprocedure('public.tfai_printed_total_read(text)') IS NOT NULL, "
                     "(SELECT count(*) FROM tfai_ledger_report)")[0]

    here = state()
    assert here[0] == 82 and here[3] is True
    back = []
    for _ in range(2):
        res = i.manage("migrate", "--database", "operator", "banking", "0028_rel_r1_nck", check=False)
        assert res.returncode == 0, res.stdout + res.stderr
        back.append(state())
        assert back[-1][0] == 42 and back[-1][3] is False and back[-1][1] != here[1] and back[-1][2].items() <= here[2].items()  # later releases add tools
        assert back[-1][4] == here[4]
        res = i.manage("migrate", "--database", "operator", "--noinput", check=False)
        assert res.returncode == 0, res.stdout + res.stderr
        i.accept_inbox()  # the forward step delivered the two functions again
        assert state() == here
    assert back[0] == back[1]
