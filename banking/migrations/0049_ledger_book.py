"""TFAI-DEC-NEXT-002, step 3 of the next version (TFAI-NVR-002, OD-161): the data structure of the ledger. The books of a fiscal year come from
the outside ledger or are kept here; the chart of accounts with the CRA codes; entries with their lines, their evidence and what they close;
the one confirmation of the lines of bank and card statements by a person; the correction of a line beside its original; an entry of the CPA
counts once, whether the ledger holds it already or not; a ledger report over closed and open years is taken for its open days.
Reversible while no person has entered anything in the new tables."""
from pathlib import Path

from django.db import migrations

BASE = (Path(__file__).resolve().parent.parent / "sql" / "book_base.sql").read_text(encoding="utf-8")
CHART = (Path(__file__).resolve().parent.parent / "sql" / "book_chart.sql").read_text(encoding="utf-8")
ENTRY = (Path(__file__).resolve().parent.parent / "sql" / "book_entry.sql").read_text(encoding="utf-8")
CONFIRM = (Path(__file__).resolve().parent.parent / "sql" / "book_confirm.sql").read_text(encoding="utf-8")
OUT = (Path(__file__).resolve().parent.parent / "sql" / "book_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "book_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0048_two_roles")]
    operations = [migrations.RunSQL(sql=[BASE, CHART, ENTRY, CONFIRM, OUT], reverse_sql=[REVERSE])]
