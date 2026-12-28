"""Review of every invoice, first by the AI and then by a person, and the two series of invoice numbers (TFAI-DEC-NEXT-003, step 4).

R-076 to R-081, R-160, R-171, R-172 and R-181. An invoice counts nowhere before a person accepted it; with the acceptance it gets the next
number of its series, which is never given twice, and the copy in the Processed folder gets that name. Schema head 68.
"""

from pathlib import Path

from django.db import migrations

BASE = (Path(__file__).resolve().parent.parent / "sql" / "review_base.sql").read_text(encoding="utf-8")
RUN = (Path(__file__).resolve().parent.parent / "sql" / "review_run.sql").read_text(encoding="utf-8")
OUT = (Path(__file__).resolve().parent.parent / "sql" / "review_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "review_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0053_exchange_rates")]
    operations = [migrations.RunSQL(sql=[BASE, RUN, OUT], reverse_sql=[REVERSE])]
