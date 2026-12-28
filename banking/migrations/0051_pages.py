"""TFAI-DEC-NEXT-002, step 3 of the next version (TFAI-NVR-002: R-030, R-033, R-034, R-035, R-043, R-103): a page asks the database once. The fiscal
years with what waits in each, also for a client; the stored original of every source that an answer names; the reason of a change from a short
list, needed in a year whose return is filed, with the filed lines that differ from today's figures; a page that asks again by itself is not
counted as use by a client and ends after 15 minutes without the person. The way back loses no data."""
from pathlib import Path

from django.db import migrations

BASE = (Path(__file__).resolve().parent.parent / "sql" / "page_base.sql").read_text(encoding="utf-8")
OUT = (Path(__file__).resolve().parent.parent / "sql" / "page_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "page_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0050_year_identity")]
    operations = [migrations.RunSQL(sql=[BASE, OUT], reverse_sql=[REVERSE])]
