"""REL-R1-FCK-001 to -003 (docs/design/TFAI_REL_R1_Review_Build_Note.md section 11): the corrections of the release check
TFAI-RR-REL-R1-007 (FSD 1.0 Part B FU-3, FU-17, FU-18; INT-015, CORE-007, LED-002, LED-010, NFR-020, NFR-021).

A total is checked against the rows its own words name, never against any sum that happens to fit. Synthetic data only: the
layouts are invented after the kinds they stand for."""
import pytest

from .test_rel_r1_fix import X, Y, moved, no, stored, total, tried
from .test_rel_r1_pdf import GL_HEAD, pdf, put, report
from .test_rel_r1_upd import CA, COLS, DATED, TB_HEAD, US, account, dated, gl_csv, imported
from .test_rel_r1_use import TB_COLS, arrive, drive_world, first_use
from .test_wp05_match import CHQ


@pytest.fixture(scope="module")
def fw(tmp_path_factory, bootstrapped):
    return drive_world(tmp_path_factory, "fck")


@pytest.fixture
def w(fw):
    return first_use(fw)


def gl(fw, w, pages):
    return tried(fw, w, pages, GL_HEAD, "ledger_report_import", kind="GL_DETAIL")


def tb(fw, w, pages):
    return tried(fw, w, pages, TB_HEAD, "trial_balance_import")


def ar(fw, w, pages):
    return tried(fw, w, pages, TB_HEAD, "ledger_report_import", kind="AR_AGING")


def one(name, amount, day="2026-03-03"):
    """An account that starts at zero and moves once, in debit."""
    return account(name, "0.00", [(day, "PAPER", amount, "", amount)], amount)


def grand(amount, label="", name="Grand total"):
    return ["", name, label, amount, "0.00", ""]


# ---------------------------------------------------------------------------------------------- REL-R1-FCK-001
@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.req("NFR-021")
def test_nothing_follows_the_grand_total_of_a_general_ledger(fw, w):
    a, b, c = one("A", "20.00"), one("B", "7.00"), one("C", "3.00")
    n = stored(w)
    #                1    2..4        5              6..8        9
    two = [[COLS, *a, grand("20.00"), *b, grand("27.00")]]                    # the review's example
    assert gl(fw, w, two) == no("row 7")                                      # the first entry below the first one
    assert gl(fw, w, [two[0][:5], two[0][5:]]) == no("row 7")                 # on another page as well
    assert gl(fw, w, [[COLS, *a, grand("20.00", "Report total", ""), *b, grand("27.00")]]) == no("row 7")
    assert gl(fw, w, [[COLS, *a, *b, grand("7.00"), grand("27.00")]]) == no("row 8")  # a part is no grand total
    # the word total alone among the rows of a page says nothing of a part
    assert gl(fw, w, [[COLS, *a, *b, ["", "", "Total", "27.00", "0.00", ""], *c, grand("30.00")]]) == no("row 10")
    assert stored(w) == n
    assert gl(fw, w, [[COLS, *a, *b, grand("27.00"), grand("27.00", "Report total", "")]]) == "RECORDED"
    assert gl(fw, w, [[COLS, *a, *b, ["", "", "Total", "27.00", "0.00", ""]], [*c, grand("30.00")]]) == "RECORDED"


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
def test_a_page_total_is_the_sum_of_its_page(fw, w):
    a, b, c = one("A", "20.00"), one("B", "7.00"), one("C", "3.00")

    def book(first, second, label="Page total", top=None):
        return [[COLS, *a, grand(first, "", top or label)], [*b, *c, grand(second, "", label)], [grand("30.00")]]

    n = stored(w)
    assert gl(fw, w, book("20.00", "30.00")) == no("row 12")                  # right as a sum to date only
    assert gl(fw, w, book("20.00", "3.00")) == no("row 12")                   # the last account of the page only
    assert gl(fw, w, book("20.00", "10.00", "Total carried forward")) == no("row 12")
    assert gl(fw, w, [[COLS, *a, grand("20.00", "", "Page total"), *b], [grand("27.00")]]) == no("row 7")  # its page goes on
    assert stored(w) == n
    assert gl(fw, w, book("20.00", "10.00")) == "RECORDED"
    assert gl(fw, w, book("20.00", "10.00", "Page 2 of 3 totals", "Page 1 of 3 totals")) == "RECORDED"
    assert gl(fw, w, book("20.00", "10.00", "Page 2 of 3 totals")) == no("row 12")  # REL-R1-CLR-005: page 2 twice
    assert gl(fw, w, book("20.00", "30.00", "Total carried forward")) == "RECORDED"
    foot = [[COLS, *a, *b, *c, grand("30.00"), grand("30.00", "", "Total for this page")]]
    assert gl(fw, w, foot) == "RECORDED"


@pytest.mark.req("LED-010")
def test_a_section_total_is_the_sum_of_its_section(fw, w):
    a, b, c, d = one("A", "20.00"), one("B", "7.00"), one("C", "3.00"), one("D", "1.00")

    def book(*sums, second="Section total"):
        s = [grand(x, "", k) for x, k in zip(sums, ("Section total", second, "Total Expenses"))]
        return [[COLS, *a, *b, s[0], *c, s[1], *d, *s[2:], grand("31.00")]]

    n = stored(w)
    assert gl(fw, w, book("27.00", "30.00")) == no("row 12")                  # a section does not hold the one before it
    assert gl(fw, w, book("7.00", "3.00")) == no("row 8")
    assert gl(fw, w, book("27.00", "3.00", "11.00")) == no("row 16")          # part of a section closed above
    assert stored(w) == n
    assert gl(fw, w, book("27.00", "3.00")) == "RECORDED"
    assert gl(fw, w, book("27.00", "3.00", "4.00")) == "RECORDED"             # with a name: a section of whole sections
    assert gl(fw, w, book("27.00", "30.00", second="Total Bank")) == "RECORDED"
    # a subtotal inside one account
    acct = moved("A", "100.00", [X, Y], "115.00", total("A", "20.00", "5.00", "Subtotal"))
    assert gl(fw, w, [[COLS, *acct]]) == "RECORDED"
    assert gl(fw, w, [put([[COLS, *acct]], 0, 4, 3, "0.00")[0]]) == no("row 5", "A")


@pytest.mark.req("LED-002")
@pytest.mark.req("INT-015")
@pytest.mark.req("NFR-021")
def test_a_trial_balance_total_is_that_of_the_rows_it_names(fw, w):
    head = ["account", "name", "debit", "credit"]
    p, q = [["1", "Cash", "5.00", ""], ["2", "Capital", "", "5.00"]], [["3", "Rent", "9.00", ""], ["4", "Loan", "", "9.00"]]

    def t(amount, name="Total", label=""):
        return [name, label, amount, amount]

    n = stored(w)
    for name in ("Grand Total", "Total", "Report total"):
        assert tb(fw, w, [[head, *p, t("5.00", name), *q, t("14.00", name)]]) == no("row 5"), name  # two balanced groups
    assert tb(fw, w, [[head, *p, t("5.00", "Grand Total")], [*q, t("14.00", "Grand Total")]]) == no("row 5")
    assert tb(fw, w, [[head, *p, t("5.00", "Page total")], [*q, t("14.00", "Page total"), t("14.00")]]) == no("row 7")
    assert tb(fw, w, [[head, *p, t("5.00", "Subtotal"), *q, t("14.00", "Subtotal"), t("14.00")]]) == no("row 7")
    assert tb(fw, w, [[head, *p, t("5.00", ""), *q, t("9.00", "")]]) == ("E-MAP-INVALID", "row 4", None, None)
    assert tb(fw, w, [[head, *p, t("5.00", "", "Total"), *q, t("9.00", "", "Total")]]) == no("row 7")  # none of the report
    assert stored(w) == n
    assert tb(fw, w, [[head, *p, t("5.00", "Page total")], [*q, t("9.00", "Page total"), t("14.00")]]) == "RECORDED"
    assert tb(fw, w, [[head, *p, t("5.00", "Subtotal"), *q, t("9.00", "Sub-total"), t("14.00", "Grand Total")]]) == "RECORDED"
    assert tb(fw, w, [[head, *p, t("5.00", "", "Total"), *q, t("14.00", "", "Total")]]) == "RECORDED"
    nil = [["5", "Nil", "0.00", "0.00"]]
    assert tb(fw, w, [[head, *p, t("5.00", "Subtotal"), *nil, t("0.00", "Subtotal"), t("5.00")]]) == "RECORDED"


@pytest.mark.req("LED-002")
@pytest.mark.req("NFR-021")
def test_a_trial_balance_csv_has_one_total_at_its_end(fw, w):
    args = dict(as_of="2026-03-31", columns=TB_COLS)

    def csv(*rows):
        text = "Account,Name,Debit,Credit\n" + "\n".join(rows) + "\n"
        out = w["i"].call(w["own"], "trial_balance_import", company_id=w["cid"], source_id=arrive(fw, w["co"], text, "tb.csv"),
                          **args)
        return no(out.get("field"), out.get("account"), out.get("rule")) if out.get("code") else "RECORDED"

    p, q = ("1,Cash,5.00,", "2,Capital,,5.00"), ("3,Rent,9.00,", "4,Loan,,9.00")
    n = stored(w)
    for name in ("Total", "Grand Total"):
        assert csv(*p, f"{name},,5.00,5.00", *q, f"{name},,14.00,14.00") == no("row 5")
    assert csv(*p, "Subtotal,,5.00,5.00", *q, "Subtotal,,14.00,14.00", "Total,,14.00,14.00") == no("row 7")
    assert csv(*p, "Page total,,5.00,5.00", *q, "Page total,,14.00,14.00", "Total,,14.00,14.00") == no("row 7")
    assert stored(w) == n
    assert csv(*p, "Subtotal,,5.00,5.00", *q, "Subtotal,,9.00,9.00", "Total,,14.00,14.00") == "RECORDED"
    assert csv(*p, "Page total,,5.00,5.00", *q, "Page total,,9.00,9.00", "Grand total,,14.00,14.00") == "RECORDED"


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
def test_any_figure_in_a_total_row_of_an_aging_is_checked(fw, w):
    rows = [["party", "document", "current", "days_1_30", "total"], ["Client A", "1", "10.00", "", "10.00"],
            ["Client A", "2", "", "2.00", "2.00"], ["Client B", "3", "", "5.00", "5.00"]]
    right = ["Total", "", "10.00", "7.00", "17.00"]

    def t(name, *cells):
        return [name, "", *cells]

    n = stored(w)
    assert ar(fw, w, [[*rows, t("Total", "999.00", "", ""), right]]) == no("row 5")       # the review's example
    assert ar(fw, w, [[*rows, t("Total", "10.00", "7.00", ""), right]]) == no("row 5")    # a blank is a zero
    assert ar(fw, w, [[*rows, t("Total", "10.00", "", "17.00"), right]]) == no("row 5")
    assert ar(fw, w, [[*rows, t("Total", "", "", "17.00"), right]]) == no("row 5")
    assert ar(fw, w, [[*rows, t("", "1.00", "", ""), right]]) == ("E-MAP-INVALID", "row 5", None, None)
    assert ar(fw, w, [[*rows[:3], t("Total for Client A", "10.00", "5.00", "15.00"), rows[3], right]]) == no("row 4")
    assert ar(fw, w, [[*rows, t("Total Client B", "10.00", "7.00", "17.00"), right]]) == no("row 5")
    assert ar(fw, w, [[*rows[:3], t("Grand total", "10.00", "2.00", "12.00"), rows[3], right]]) == no("row 5")
    assert ar(fw, w, [[*rows[:3], t("Total for Client A", "10.00", "2.00", "12.00"), rows[3]]]) == no("total", rule=None)
    assert stored(w) == n
    assert ar(fw, w, [[*rows, t("Total", "", "", ""), right]]) == "RECORDED"              # no figure is no total
    assert ar(fw, w, [[*rows[:3], t("Total for Client A", "10.00", "2.00", "12.00"), rows[3],
                       t("Total for Client B", "", "5.00", "5.00"), t("Grand total", "10.00", "7.00", "17.00")]]) == "RECORDED"
    assert ar(fw, w, [[*rows[:3], t("Page total", "10.00", "2.00", "12.00")],
                      [rows[3], t("Page total", "0.00", "5.00", "5.00"), right]]) == "RECORDED"


# ---------------------------------------------------------------------------------------------- REL-R1-FCK-002
ONE = {"date": "Date", "description": "Memo", "debit": "Debit", "credit": "Credit", "balance": "Balance"}


@pytest.mark.req("INT-015")
@pytest.mark.req("LED-010")
@pytest.mark.req("NFR-020")
@pytest.mark.parametrize("shown", ["20.00", ""], ids=["running", "none"])
def test_every_refusal_of_a_closing_balance_names_the_row_and_the_account(fw, w, shown):
    rule = "OPENING_PLUS_MOVEMENTS"
    rows = [COLS, *one("A", "7.00"), *account("B", "0.00", [("2026-03-03", "X", "20.00", "", shown)], "25.00")]
    n = stored(w)
    assert gl(fw, w, [rows]) == no("row 7", "B", rule)

    def csv(args):
        out = w["i"].call(w["own"], "ledger_report_import", company_id=w["cid"], **args)
        assert set(out) <= {"ok", "code", "message", "field", "account", "rule", "request_id", "correlation_id"}, out
        return out["code"], out["field"], out["rule"], out["account"]

    assert csv(gl_csv(fw, w, rows)) == no("row 9", "B", rule)
    text = f"Date,Memo,Debit,Credit,Balance\n,Starting Balance,,,0.00\n2026-03-03,X,20.00,,{shown}\n,Ending Balance,,,25.00\n"
    args = dict(source_id=arrive(fw, w["co"], text, "gl.csv"), kind="GL_DETAIL", account_code=CHQ, as_of="2026-03-31", columns=ONE)
    assert csv(args) == no("row 4", CHQ, rule)
    late = [COLS, *one("A", "7.00"), ["2026-03-09", "A", "LATE", "1.00", "", ""]]
    assert gl(fw, w, [late]) == no("row 5", "A", "CLOSING_LAST")
    # a bank account number in the name of an account is masked
    long = [COLS, *account("Chequing 123456789012", "0.00", [("2026-03-03", "X", "20.00", "", shown)], "25.00")]
    code, field, _, name = gl(fw, w, [long])
    assert (code, field) == ("E-LEDGER-BALANCE", "row 4") and name.startswith("Chequing ") and "12345678" not in name
    assert stored(w) == n


# ---------------------------------------------------------------------------------------------- REL-R1-FCK-003
def outcome(fw, w, top, form=US, first="2026-03-01", last="2026-03-31", days=("03/04/2026", "03/05/2026"), given=True):
    args = dict(DATED, date_format=form, as_of=last, period_start=first,
                source_id=arrive(fw, w["co"], dated(*days, top), "gl.csv"))
    if not given:
        args.pop("as_of"), args.pop("period_start")
    return w["i"].call(w["own"], "ledger_report_import", company_id=w["cid"], **args)


@pytest.mark.req("LED-002")
@pytest.mark.req("INT-002")
@pytest.mark.parametrize("other", [
    "As of 04/30/2026", "As of 30/04/2026", "As of 4/30/26", "As of 30-04-2026", "As of 30.04.2026", "As of 2026/04/30",
    "As of 20260430", "As of April 30", "As of April 2026", "As of 04/03/2026", "Period ending 04/30/2026",
    "For the three months ended April 30, 2026", "Balances as of 04/30/2026 (unaudited)", "03/01/2026 - 04/30/2026",
    "03/01/2026 to 04/30/2026", "Period: 03/01/2026 04/30/2026", "January 1 - April 30, 2026", "Period: April 2026",
    "As of 2026-04-30", "Fiscal year 2025 to 2026", "March 1, 2026 through 04/30/2026",
])
@pytest.mark.parametrize("given", [True, False], ids=["called", "printed"])
def test_a_line_that_claims_another_end_in_any_spelling_settles_nothing(fw, w, other, given):
    """The review's example: 'As of March 31, 2026' and 'As of 04/30/2026'; 03/04/2026 is 4 March or 3 April."""
    n = stored(w)
    good = '"As of March 31, 2026"\n' if given else "As of,2026-03-31\n"
    for top in (f'{good}"{other}"\n', f'"{other}"\n{good}'):
        out = outcome(fw, w, top, given=given)
        assert (out["code"], out["field"], out["rule"]) == ("E-INPUT", "row 4", "DATE_AMBIGUOUS"), (top, out)
    assert stored(w) == n


@pytest.mark.req("LED-002")
@pytest.mark.req("INT-002")
def test_a_line_that_claims_another_start_settles_nothing(fw, w):
    """Day first: 03/04 is 3 April, or 4 March, which only the first day of the period excludes."""
    april = dict(form=CA, first="2026-04-01", last="2026-04-30", days=("03/04/2026", "02/04/2026"))
    for other in ("From 03/15/2026", "Starting March 1", "03/15/2026 to 04/30/2026", "From 2026/03/01", "Since 01/03/2026",
                  "Between 03/01/2026 and 04/30/2026", "Beginning March 2026"):
        out = outcome(fw, w, f'From,2026-04-01\nTo,2026-04-30\n"{other}"\n', **april)
        assert out.get("rule") == "DATE_AMBIGUOUS", (other, out)
    for other in ("From 1 April 2026", "Beginning April 2026", "Printed on 03/15/2026"):
        out = outcome(fw, w, f'From,2026-04-01\nTo,2026-04-30\n"{other}"\n', **april)
        assert out.get("ok") is True, (other, out)


@pytest.mark.req("LED-002")
@pytest.mark.req("INT-002")
@pytest.mark.parametrize("other", [
    "As of 03/31/2026", "As of 31/03/2026", "Period ending 2026-03-31", "Period: March 2026", "From March 1, 2026",
    "Generated 04/09/2026", "Printed on April 9, 2026 at 10:00", "Prepared 2026-04-09", "Report date: 04/09/2026",
    "Synthetic Company Inc.", "Accrual basis, CAD", "March 1, 2026 to 03/31/2026", "Period from 2026-03-01",
])
def test_a_line_that_claims_the_same_period_or_none_does_no_harm(fw, w, other):
    out = outcome(fw, w, f'"As of March 31, 2026"\n"{other}"\n')
    assert out.get("ok") is True, out
    assert w["i"].sql("SELECT entry_date::text FROM tfai_ledger_detail_line WHERE report_id = %s ORDER BY line_no",
                      [out["report_id"]]) == [("2026-03-04",), ("2026-03-05",)]


# ---------------------------------------------------------------------------------------------- the words of a total
@pytest.mark.req("NFR-021")
def test_the_words_of_a_row_say_what_it_is_the_total_of(w):
    kinds = {
        "Total": "PLAIN", "TOTALS": "PLAIN", "Totals and Ending Balance": "PLAIN", "Total (CAD)": "PLAIN", "Grand Total": "GRAND",
        "Report totals:": "GRAND", "Total for all accounts": "GRAND", "Overall total": "GRAND", "Page total": "PAGE",
        "Page 3 total": "PAGE", "Total for page 3": "PAGE", "Total this page": "PAGE", "Page 1 of 4 totals": "PAGE",
        "Total carried forward": "RUNNING", "Page total c/f": "RUNNING", "Total to date": "RUNNING", "Running total": "RUNNING",
        "Subtotal": "SUBTOTAL", "Sub-total": "SUBTOTAL", "Section total": "SECTION", "Group sub-total": "SECTION",
        "Total for this account": "PLAIN", "Total Assets": "NAMED",
        "Total for 1000 Bank": "NAMED", "Totally Synthetic Ltd": None, "Closing balance": None, "": None}
    assert dict(w["i"].sql("SELECT x, tfai_printed_total_kind(x) FROM unnest(%s::text[]) x", [list(kinds)])) == kinds


# ---------------------------------------------------------------------------------------------- the migration
@pytest.mark.req("OPS-015")
def test_the_corrections_are_reversible_and_come_back_the_same(tmp_path_factory, bootstrapped):
    """44 -> 39 -> 44 with a reading imported: every function, privilege and tool text, and the rows."""
    fw = drive_world(tmp_path_factory, "fckrev")
    w = first_use(fw)
    i = w["i"]
    report(w, pdf(fw, w["co"], "gl.pdf"), [[COLS, *one("A", "20.00"), grand("20.00")]], GL_HEAD, "GL_DETAIL")

    def state():
        return i.sql("SELECT (SELECT schema_head FROM tfai_instance), (SELECT md5(string_agg(pg_get_functiondef(p.oid) || "
                     "coalesce(p.proacl::text, '') || p.proowner, '|' ORDER BY p.oid::regprocedure::text COLLATE \"C\")) "
                     "FROM pg_proc p WHERE pronamespace = 'public'::regnamespace AND prokind = 'f'), "
                     "(SELECT md5(string_agg(t::text, '|' ORDER BY name)) FROM tfai_tool t), "
                     "to_regprocedure('public.tfai_printed_total_kind(text)') IS NOT NULL, "
                     "to_regprocedure('public.tfai_ledger_total_rows(jsonb, text, int, boolean)') IS NOT NULL, "
                     "(SELECT count(*) FROM tfai_ledger_report)")[0]

    here = state()
    assert here[0] == 62 and (here[3], here[4]) == (True, False)
    texts = dict(i.sql("SELECT name, description FROM tfai_tool WHERE name IN ('ledger_report_import', 'trial_balance_import')"))
    assert "of a page Page total, of a section Subtotal" in texts["ledger_report_import"]
    assert "every total row kept, named as printed" in texts["ledger_report_import"]
    assert "of a page with the account Page total" in texts["trial_balance_import"]
    back = []
    for _ in range(2):
        res = i.manage("migrate", "--database", "operator", "banking", "0025_rel_r1_fix", check=False)
        assert res.returncode == 0, res.stdout + res.stderr
        back.append(state())
        assert back[-1][0] == 39 and (back[-1][3], back[-1][4]) == (False, True) and back[-1][5] == here[5]
        assert back[-1][1] != here[1] and back[-1][2] != here[2]
        res = i.manage("migrate", "--database", "operator", "--noinput", check=False)
        assert res.returncode == 0, res.stdout + res.stderr
        i.accept_inbox()  # the forward step delivered the two functions again
        assert state() == here
    assert back[0] == back[1]
