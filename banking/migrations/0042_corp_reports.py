"""WP-15 (TFAI-DEC-R1B-002): the registers of the company and the reports of 50-Corp-Reports: fixed assets, prepaid and accrued amounts,
investments and slips, loans, shareholder accounts, dividends, CRA accounts, and what is worked out from them. Schema head 56. Reversible."""
from pathlib import Path

from django.db import migrations

BASE = (Path(__file__).resolve().parent.parent / "sql" / "corp_base.sql").read_text(encoding="utf-8")
RUN = (Path(__file__).resolve().parent.parent / "sql" / "corp_run.sql").read_text(encoding="utf-8")
OUT = (Path(__file__).resolve().parent.parent / "sql" / "corp_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "corp_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0041_calendar")]
    operations = [migrations.RunSQL(sql=[BASE, RUN, OUT], reverse_sql=[REVERSE])]
