"""Import of a whole fiscal year and the fixed reader of the Wave reports with its six checks (TFAI-DEC-NEXT-003, step 4).

R-069 to R-072, R-075, R-169 and R-170. A report with text is used without a confirmation when its checks pass; one that an AI read from a picture
waits for one confirmation of the whole. Rows dated before the first fiscal year follow the answer of the CPA or the owner. Schema head 69.
"""

from pathlib import Path

from django.db import migrations

BASE = (Path(__file__).resolve().parent.parent / "sql" / "wave_base.sql").read_text(encoding="utf-8")
RUN = (Path(__file__).resolve().parent.parent / "sql" / "wave_run.sql").read_text(encoding="utf-8")
OUT = (Path(__file__).resolve().parent.parent / "sql" / "wave_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wave_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0054_invoice_review")]
    operations = [migrations.RunSQL(sql=[BASE, RUN, OUT], reverse_sql=[REVERSE])]
