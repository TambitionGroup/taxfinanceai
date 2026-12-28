"""The reconciliation of a fiscal year (TFAI-DEC-NEXT-004, step 5; design section 11).

R-086 to R-092, R-175, R-193: what is confirmed and reviewed against the ledger, a report with its groups that is kept for each run, reasons for
differences, the interim view. Closes limit 34 of step 3 and limits 6 and 31 of step 4. Schema head 77.
"""

from pathlib import Path

from django.db import migrations

BASE = (Path(__file__).resolve().parent.parent / "sql" / "rec_base.sql").read_text(encoding="utf-8")
RUN = (Path(__file__).resolve().parent.parent / "sql" / "rec_run.sql").read_text(encoding="utf-8")
OUT = (Path(__file__).resolve().parent.parent / "sql" / "rec_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "rec_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0062_credit_note")]
    operations = [migrations.RunSQL(sql=[BASE, RUN, OUT], reverse_sql=[REVERSE])]
