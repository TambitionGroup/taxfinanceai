"""Changes in the Inbox until the year is closed (TFAI-DEC-NEXT-003, step 4).

R-057, R-059 to R-063, R-066, R-067, OD-113: a person corrects the year or the kind of a file, takes it out and takes it back; what was read from it
counts accordingly, the copy follows, an invoice number becomes void, and the papers of the year are marked and written anew. The same content under
another name, another year or kind and the labels of two companies wait for a person. Schema head 72.
"""

from pathlib import Path

from django.db import migrations

BASE = (Path(__file__).resolve().parent.parent / "sql" / "inbox_change_base.sql").read_text(encoding="utf-8")
RUN = (Path(__file__).resolve().parent.parent / "sql" / "inbox_change_run.sql").read_text(encoding="utf-8")
OUT = (Path(__file__).resolve().parent.parent / "sql" / "inbox_change_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "inbox_change_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0057_pay_runs")]
    operations = [migrations.RunSQL(sql=[BASE, RUN, OUT], reverse_sql=[REVERSE])]
