"""TFAI-DEC-NEXT-003, step 4 of the next version (TFAI-NVR-002 OD-160; requirements R-187 to R-192): exchange rates. The daily rates of the Bank of
Canada come in by themselves, with day and time of retrieval; an own rate of the owner or the CPA for one currency and one day wins, then the amount
on the statement, then the Bank's rate. Rates typed in before stay readable and go on counting only for years that are locked. Amounts of open years
that change stand in a list. Not reversed once a rate is recorded."""
from pathlib import Path

from django.db import migrations

BASE = (Path(__file__).resolve().parent.parent / "sql" / "fx_base.sql").read_text(encoding="utf-8")
RUN = (Path(__file__).resolve().parent.parent / "sql" / "fx_run.sql").read_text(encoding="utf-8")
OUT = (Path(__file__).resolve().parent.parent / "sql" / "fx_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "fx_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0052_rights")]
    operations = [migrations.RunSQL(sql=[BASE, RUN, OUT], reverse_sql=[REVERSE])]
