"""Every document format of the first use, on the path of real use: from the Drive Inbox to a COMPLETE reconciliation
(FSD 1.0 Part B FU-3 item 4, FU-17, FU-18, FU-25; INT-001, INT-017, BNK-002, LED-001; REL-R1-USE-002 to -004, build note
section 8).

Bank statements: PDF, CSV, HTML file, the text of an e-mail, an HTML e-mail body, a PDF and a CSV attached to an e-mail,
and a CSV without column names. Ledger reports: PDF and CSV, in the layout of the example ledger and in one that prints
each account as a heading, dates as MM/DD/YYYY and other column names. The e-mail is a message file (.eml) in the Inbox.
Synthetic data only: the layouts are invented after the kinds they stand for, no file of a bank or a package is used."""
import base64
import uuid

import pytest

from .test_rel_r1_pdf import GL_HEAD, GL_ROWS, line, pdf, reconcile, refused, report, statement
from .test_rel_r1_use import MARCH, arrive, drive_world, first_use, st_args
from .test_rel_r1_use import statement as statement_csv
from .test_wp02_intake import CSV, PDF, ag, ok
from .test_wp05_match import CHQ
from .test_wp03_formats import EML, TXT, close, derive, mine, source, start, work

HTML = "text/html"
SECTIONS = "\n".join([
    "Synthetic Co Ltd,,,,,,", "General Ledger,,,,,,", '"January 1 - March 31, 2026",,,,,,', "",
    ",Date,Transaction Type,Num,Memo/Description,Debit,Credit,Balance",
    "Chequing,,,,,,,",
    ",Beginning Balance,,,,,,\"10,000.00\"",
    ",03/03/2026,Expense,,OFFICE DEPOT,,84.10,\"9,915.90\"",
    ",03/12/2026,Payment,,DEPOSIT INV-2001,\"2,500.00\",,\"12,415.90\"",
    ",03/25/2026,Expense,,MONTHLY FEE,,20.00,\"12,395.90\"",
    "Total for Chequing,,,,,\"$2,500.00\",$104.10,",
    "5010 Office supplies,,,,,,,",
    ",03/03/2026,Expense,,\"Paper, pens\",84.10,,84.10",
    "Total for 5010 Office supplies,,,,,$84.10,$0.00,",
    "Accrual basis"]) + "\n"
SECTION_ARGS = dict(kind="GL_DETAIL", as_of="2026-03-31", period_start="2026-01-01", date_format="%m/%d/%Y",
                    account_sections=True, columns={"date": "Date", "description": "Memo/Description", "debit": "Debit",
                                                    "credit": "Credit", "balance": "Balance"})
CHART = f"code,name\n{CHQ},Chequing\n5010,Office supplies\n"


@pytest.fixture(scope="module")
def fw(tmp_path_factory, bootstrapped):
    return drive_world(tmp_path_factory, "formats")


@pytest.fixture
def w(fw):
    return first_use(fw)


def inbox(fw, w, data, media, name):
    start(fw, w["co"])
    return source(fw, w["co"], data + uuid.uuid4().hex.encode(), media=media, name=name)


def member(fw, w, method, path, data, media):
    """A part of an e-mail message from the Inbox as the agent takes it out: a verified file of its own in Processed."""
    sid, _ = inbox(fw, w, b"From: bank@synthetic.invalid\r\nSubject: Statement\r\n\r\n", EML, "statement.eml")
    out = ok(derive(fw, w["co"], sid, method, path, data, media=media))
    assert out["outcome"] == "REGISTERED", out
    ok(close(fw, w["co"], sid, "EXPANDED", members=1))
    got = w["i"].ok(w["own"], "source_get", company_id=w["cid"], source_id=out["source_id"])
    rev = w["i"].sql("SELECT copy_file ->> 'head_revision' FROM (SELECT copy -> 'm1' copy_file FROM "
                     "tfai_verification_receipt WHERE source_id = %s) q", [out["source_id"]])[0][0]
    return out["source_id"], {"file_id": got["copy_file_id"], "m1": {"head_revision": rev}}


def by_host(media, name):
    return lambda fw, w: statement(w, fw, inbox(fw, w, b"synthetic ", media, name))


def by_mail(method, path, media):
    return lambda fw, w: statement(w, fw, member(fw, w, method, path, b"synthetic " + uuid.uuid4().hex.encode(), media))


def by_csv(fw, w):
    st = w["i"].ok(w["own"], "statement_import", **st_args(w, arrive(fw, w["co"], statement_csv(), "bank.csv")))
    assert st["balance_state"] == "BALANCED", st


def by_mailed_csv(fw, w):
    data = statement_csv().encode()
    sid, _ = member(fw, w, "MIME_DECODE", "2/march.csv", data, CSV)
    item, = mine(work(fw), sid)
    assert item["action"] == "PARSE", item
    ok(ag(fw, "agent_parse_source", {"company_id": w["cid"], "source_id": sid, "copy_file_id": item["copy_file_id"],
                                     "copy_revision": item["copy_revision"],
                                     "bytes_base64": base64.b64encode(data).decode()}, company=w["cid"]))
    st = w["i"].ok(w["own"], "statement_import", **st_args(w, sid))
    assert st["balance_state"] == "BALANCED", st


def by_plain_csv(fw, w):
    """No column names: no mapping can name a column, so the AI host reads the file like a PDF."""
    text = "".join(f"{d},{t},{a}\n" for d, t, a in MARCH).encode()
    statement(w, fw, inbox(fw, w, text, CSV, "bank.csv"))


STATEMENTS = {
    "pdf": by_host(PDF, "statement.pdf"), "csv": by_csv, "html": by_host(HTML, "statement.html"),
    "mail-text": by_mail("EML_TEXT", "body.txt", TXT), "mail-html": by_mail("EML_HTML_PDF", "body.pdf", PDF),
    "mail-pdf": by_mail("MIME_DECODE", "2/march.pdf", PDF), "mail-csv": by_mailed_csv, "csv-no-names": by_plain_csv,
}


def ledger_csv(fw, w):
    text = "\n".join(["Account Transactions", "Date Range: 2026-01-01 to 2026-03-31", ""]
                     + [line(r) for p in GL_ROWS for r in p]) + "\n"
    return w["i"].ok(w["own"], "ledger_report_import", company_id=w["cid"], source_id=arrive(fw, w["co"], text, "gl.csv"),
                     kind="GL_DETAIL", columns={c: c for c in GL_ROWS[0][0]})


def chart(fw, w):
    w["i"].ok(w["own"], "ledger_report_import", company_id=w["cid"], source_id=arrive(fw, w["co"], CHART, "chart.csv"),
              kind="CHART_OF_ACCOUNTS", columns={"code": "code", "name": "name"}, as_of="2026-03-31")


def sections_csv(fw, w):
    chart(fw, w)
    return w["i"].ok(w["own"], "ledger_report_import", company_id=w["cid"],
                     source_id=arrive(fw, w["co"], SECTIONS, "ledger.csv"), **SECTION_ARGS)


LEDGERS = {
    "pdf": lambda fw, w: report(w, pdf(fw, w["co"], "gl.pdf"), GL_ROWS, GL_HEAD, "GL_DETAIL")[1],
    "csv": ledger_csv, "csv-other-ledger": sections_csv,
    # one signed amount column (debit positive), as other ledgers print it
    "pdf-other-ledger": lambda fw, w: report(w, pdf(fw, w["co"], "gl.pdf"), [[
        ["date", "account", "description", "amount", "balance"], ["", CHQ, "Opening Balance", "", "10000.00"],
        ["2026-03-03", CHQ, "OFFICE DEPOT", "-84.10", "9915.90"],
        ["2026-03-12", CHQ, "DEPOSIT INV-2001", "2500.00", "12415.90"],
        ["2026-03-25", CHQ, "MONTHLY FEE", "-20.00", "12395.90"],
        ["", CHQ, "Closing Balance", "", "12395.90"]]], GL_HEAD, "GL_DETAIL")[1],
}


def complete(w, snapshot):
    run, rep = reconcile(w)
    assert run["snapshot_id"] == snapshot, run
    assert (rep["state"], rep["exportable_as_final"], rep["reasons"]) == ("COMPLETE", True, []), rep


@pytest.mark.req("INT-001")
@pytest.mark.req("INT-017")
@pytest.mark.req("BNK-002")
@pytest.mark.parametrize("fmt", STATEMENTS)
def test_a_statement_of_every_format_is_reconciled(fw, w, fmt):
    STATEMENTS[fmt](fw, w)
    complete(w, LEDGERS["pdf"](fw, w)["snapshot_id"])


@pytest.mark.req("LED-001")
@pytest.mark.req("LED-002")
@pytest.mark.parametrize("fmt", LEDGERS)
def test_a_ledger_report_of_every_format_and_layout_is_reconciled(fw, w, fmt):
    statement(w, fw)
    complete(w, LEDGERS[fmt](fw, w)["snapshot_id"])


@pytest.mark.req("LED-001")
def test_an_account_heading_is_read_as_its_code_and_every_row_is_placed(fw, w):
    gl = sections_csv(fw, w)
    assert w["i"].sql("SELECT source_row, entry_date::text, account_code, description, debit_minor, credit_minor FROM "
                      "tfai_ledger_detail_line WHERE report_id = %s ORDER BY line_no", [gl["report_id"]]) == [
        (8, "2026-03-03", CHQ, "OFFICE DEPOT", 0, 8410), (9, "2026-03-12", CHQ, "DEPOSIT INV-2001", 250000, 0),
        (10, "2026-03-25", CHQ, "MONTHLY FEE", 0, 2000), (13, "2026-03-03", "5010", "Paper, pens", 8410, 0)]
    assert w["i"].sql("SELECT coverage_from::text, coverage_to::text, openings FROM tfai_ledger_report WHERE id = %s",
                      [gl["report_id"]]) == [("2026-01-01", "2026-03-31", {CHQ: 1000000})]


@pytest.mark.req("LED-001")
def test_a_layout_that_cannot_be_read_for_certain_is_refused_with_its_row(fw, w):
    def answer(text, **over):
        sid = arrive(fw, w["co"], text, "ledger.csv")
        return refused(w, "ledger_report_import", source_id=sid, **{**SECTION_ARGS, **over})

    assert answer(SECTIONS, date_format=None)[0] == "E-INPUT"  # the dates are not YYYY-MM-DD and nothing says so
    assert answer(SECTIONS + " ", date_format="%d/%m/%Y")[0] == "E-INPUT"  # the wrong form: 03/25 is no date
    assert answer(SECTIONS + "  ", date_format="MM/DD") == ("E-INPUT", "date_format")
    assert answer(SECTIONS + "\n", period_start="2026-03-10") == ("E-SNAPSHOT-PERIOD", "row 8")
    assert answer(SECTIONS + "\n\n", columns={**SECTION_ARGS["columns"], "account": "Num"}) == ("E-INPUT", "account_sections")
    rows = SECTIONS.split("\n")
    no_total = "\n".join(rows[:10] + rows[11:])  # a one-cell line under open rows may be the text of a row
    assert answer(no_total) == ("E-MAP-INVALID", "row 11")
    after = "\n".join(rows[:11] + [",03/30/2026,Expense,,LATE,,1.00,1.00"] + rows[11:])  # under no heading that was read
    assert answer(after) == ("E-MAP-INVALID", "row 12")


@pytest.mark.req("LED-010")
def test_a_trial_balance_with_titles_and_an_unnamed_account_column_is_imported(fw, w):
    text = ("Synthetic Co Ltd\nTrial Balance\n\"As of March 31, 2026\"\n\n,Debit,Credit\n1010 Chequing,\"5,000.00\",\n"
            "3000 Equity,,\"5,000.00\"\nTOTAL,\"$5,000.00\",\"$5,000.00\"\n\nAccrual basis\n")
    tb = w["i"].ok(w["own"], "trial_balance_import", company_id=w["cid"], source_id=arrive(fw, w["co"], text, "tb.csv"),
                   as_of="2026-03-31", columns={"account": "#1", "debit": "Debit", "credit": "Credit"})
    assert w["i"].sql("SELECT account_code, debit_minor, credit_minor FROM tfai_ledger_report_line WHERE report_id = %s "
                      "ORDER BY line_no", [tb["trial_balance_id"]]) == [("1010 Chequing", 500000, 0), ("3000 Equity", 0, 500000)]
