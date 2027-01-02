"""Step 7 of the next version: bookkeeping and invoicing (TFAI-DEC-NEXT-007). Schema head 82.

first_run.sql corrects what the comparison with a filed year showed. trade_base.sql holds the tables of the step.
press_run.sql is the list "Match invoices" with its one confirmation, and the names of the copies. mail_run.sql reads the
owner's own Outlook mailbox in two ways, through the server and through the owner's Claude, and connects it.
The package MAIL_INTAKE_V1 says how the owner's Claude does it; like those of 0044 it is held by its sha256.
trade_run.sql holds customers, suppliers, products, sales taxes, the look of the invoices and the lists as CSV.
sale_book.sql gives the accounts that the program itself books to a purpose, and splits the one door to the ledger.
sale_run.sql is the form of quotes, invoices and plans with its check, the one calculation and the paper;
sale_act.sql is what happens to them: number, entry, credit note, rhythm of a plan, lists and tools.
settle_run.sql is what customers pay and what suppliers are paid, credit, refunds and write-offs with their entries, and the
bank lines that prove them; settle_act.sql shows them and holds the receipt, the statement of a customer, the tools and the patches.
bill_run.sql enters the accepted invoices in the company's own ledger: lines, assets, costs paid ahead, bills whose paper follows.
post_run.sql is the one list of all transactions, and the entries that a person makes by hand or from a bank line: parts,
transfers, journals, two proofs of one entry, many at once.
books_run.sql holds the accounts of the ledger, and the comparison of every bank and card account with its last statement.
bankfile_run.sql takes in the OFX, QBO and QFX files of the banks: known lines are recognised, and a file that does not fit stops.
invest_run.sql counts the securities of the investment accounts from their confirmed lines: units, average cost, gain and entries.
owed_run.sql books approved pay runs and filed GST/HST returns, and the bank lines that pay them.
year_run.sql books the year-end entries in one press, and the entries of the CPA in a year whose books are kept here.
change_run.sql changes a company from its outside ledger to own books on the first day of a fiscal year, in five steps.
report_run.sql says what the reports of the books are made of: movements by invoice and by payment, balances, and the table.
report_book.sql makes the 13 reports of the books from them, report_pay.sql the two reports of the payroll.
report_act.sql answers for one report, for the entries behind a figure, for a year kept in Wave, and orders PDF and CSV.
dividend_run.sql works out the income tax that the books do not show yet, the money of the next months and the three limits of a
dividend; dividend_act.sql takes a dividend from the plan over the signed resolution to the bank line that paid it.
pack_run.sql counts the nine internal reports of a year, a quarter or a month, and checks every number of the sentences about them.
t2_run.sql corrects the lines of the T2 draft that were compared with the forms of the CRA.
pass_run.sql holds what the full pass over the whole version corrected in functions of earlier steps (TFAI-DEC-NEXT-008).
"""
import hashlib
import json
from pathlib import Path

from django.db import migrations

FIRST = (Path(__file__).resolve().parent.parent / "sql" / "first_run.sql").read_text(encoding="utf-8")
BASE = (Path(__file__).resolve().parent.parent / "sql" / "trade_base.sql").read_text(encoding="utf-8")
PRESS = (Path(__file__).resolve().parent.parent / "sql" / "press_run.sql").read_text(encoding="utf-8")
MAIL = (Path(__file__).resolve().parent.parent / "sql" / "mail_run.sql").read_text(encoding="utf-8")
TRADE = (Path(__file__).resolve().parent.parent / "sql" / "trade_run.sql").read_text(encoding="utf-8")
SALE_BOOK = (Path(__file__).resolve().parent.parent / "sql" / "sale_book.sql").read_text(encoding="utf-8")
SALE = (Path(__file__).resolve().parent.parent / "sql" / "sale_run.sql").read_text(encoding="utf-8")
SALE_ACT = (Path(__file__).resolve().parent.parent / "sql" / "sale_act.sql").read_text(encoding="utf-8")
SETTLE = (Path(__file__).resolve().parent.parent / "sql" / "settle_run.sql").read_text(encoding="utf-8")
SETTLE_ACT = (Path(__file__).resolve().parent.parent / "sql" / "settle_act.sql").read_text(encoding="utf-8")
BILL = (Path(__file__).resolve().parent.parent / "sql" / "bill_run.sql").read_text(encoding="utf-8")
POST = (Path(__file__).resolve().parent.parent / "sql" / "post_run.sql").read_text(encoding="utf-8")
BOOKS = (Path(__file__).resolve().parent.parent / "sql" / "books_run.sql").read_text(encoding="utf-8")
BANK_FILE = (Path(__file__).resolve().parent.parent / "sql" / "bankfile_run.sql").read_text(encoding="utf-8")
INVEST = (Path(__file__).resolve().parent.parent / "sql" / "invest_run.sql").read_text(encoding="utf-8")
OWED = (Path(__file__).resolve().parent.parent / "sql" / "owed_run.sql").read_text(encoding="utf-8")
YEAR = (Path(__file__).resolve().parent.parent / "sql" / "year_run.sql").read_text(encoding="utf-8")
CHANGE = (Path(__file__).resolve().parent.parent / "sql" / "change_run.sql").read_text(encoding="utf-8")
REPORT = (Path(__file__).resolve().parent.parent / "sql" / "report_run.sql").read_text(encoding="utf-8")
REPORT_BOOK = (Path(__file__).resolve().parent.parent / "sql" / "report_book.sql").read_text(encoding="utf-8")
REPORT_PAY = (Path(__file__).resolve().parent.parent / "sql" / "report_pay.sql").read_text(encoding="utf-8")
REPORT_ACT = (Path(__file__).resolve().parent.parent / "sql" / "report_act.sql").read_text(encoding="utf-8")
DIVIDEND = (Path(__file__).resolve().parent.parent / "sql" / "dividend_run.sql").read_text(encoding="utf-8")
DIVIDEND_ACT = (Path(__file__).resolve().parent.parent / "sql" / "dividend_act.sql").read_text(encoding="utf-8")
PACK = (Path(__file__).resolve().parent.parent / "sql" / "pack_run.sql").read_text(encoding="utf-8")
T2 = (Path(__file__).resolve().parent.parent / "sql" / "t2_run.sql").read_text(encoding="utf-8")
PASS = (Path(__file__).resolve().parent.parent / "sql" / "pass_run.sql").read_text(encoding="utf-8")
PASS_REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "pass_reverse.sql").read_text(encoding="utf-8")
OUT = (Path(__file__).resolve().parent.parent / "sql" / "trade_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "trade_reverse.sql").read_text(encoding="utf-8")

# package.json followed by SKILL.md. A changed package is a new directory with a new version and a later migration.
PACKAGE = Path(__file__).resolve().parent.parent.parent / "skills" / "packages" / "MAIL_INTAKE_V1"
PACKAGE_SHA256 = "632d9244f0ebc42b4f7302bce40ac9f0ab1cd4218e32d8ae9e0fe3264a0d8783"


def add_package(apps, schema_editor):
    package, says = ((PACKAGE / name).read_bytes() for name in ("package.json", "SKILL.md"))
    if hashlib.sha256(package + says).hexdigest() != PACKAGE_SHA256:
        raise ValueError(f"the package {PACKAGE.name} is not the one of this release")
    spec = json.loads(package) | {"instructions": says.decode("utf-8").strip()}
    with schema_editor.connection.cursor() as cur:
        cur.execute("INSERT INTO public.tfai_skill_template (key, version, spec, sha256, enabled) "
                    "SELECT s ->> 'key', (s ->> 'version')::int, s, encode(sha256(convert_to(s::text, 'UTF8')), 'hex'), true FROM (SELECT %s::jsonb) x (s)", [json.dumps(spec, ensure_ascii=False)])


class Migration(migrations.Migration):
    dependencies = [("banking", "0067_platform_store")]

    operations = [migrations.RunSQL(sql=[FIRST, BASE, PRESS, MAIL, TRADE, SALE_BOOK, SALE, SALE_ACT, SETTLE,
                                         SETTLE_ACT, BILL, POST, BOOKS, BANK_FILE, INVEST, OWED, YEAR, CHANGE,
                                         REPORT, REPORT_BOOK, REPORT_PAY, REPORT_ACT, DIVIDEND, DIVIDEND_ACT, PACK, T2, PASS,
                                         OUT], reverse_sql=[PASS_REVERSE, REVERSE]),
                  migrations.RunPython(add_package, migrations.RunPython.noop)]
