"""Bank and card statements as a batch with one confirmation; only confirmed lines count (TFAI-DEC-NEXT-003, step 4).

R-195 to R-197 and R-124; closes the known limits 1 and 19 of step 3: the readers of bank lines and of closing balances use lines that a person
confirmed, and a statement that waits is counted among the open matters of its year. Schema head 70.
"""

from pathlib import Path

from django.db import migrations

BASE = (Path(__file__).resolve().parent.parent / "sql" / "lines_base.sql").read_text(encoding="utf-8")
RUN = (Path(__file__).resolve().parent.parent / "sql" / "lines_run.sql").read_text(encoding="utf-8")
OUT = (Path(__file__).resolve().parent.parent / "sql" / "lines_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "lines_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0055_year_import")]
    operations = [migrations.RunSQL(sql=[BASE, RUN, OUT], reverse_sql=[REVERSE])]
