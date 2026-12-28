"""Approval of a pay run with pay slips and payment notice, timesheets of every form, office and vehicle costs (TFAI-DEC-NEXT-003, step 4).

R-082 to R-085, R-131, R-134, R-173, R-174: a person approves the calculated run, the pay slips are written into the Inbox folder of the timesheets
and never read again as papers; timesheets that are not the form of the system count after a confirmation; wages paid outside are asked for; a cost
of the office or the vehicle can be entered and reviewed by itself. Schema head 71.
"""

from pathlib import Path

from django.db import migrations

BASE = (Path(__file__).resolve().parent.parent / "sql" / "pay_base.sql").read_text(encoding="utf-8")
RUN = (Path(__file__).resolve().parent.parent / "sql" / "pay_run.sql").read_text(encoding="utf-8")
OUT = (Path(__file__).resolve().parent.parent / "sql" / "pay_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "pay_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0056_statement_batch")]
    operations = [migrations.RunSQL(sql=[BASE, RUN, OUT], reverse_sql=[REVERSE])]
