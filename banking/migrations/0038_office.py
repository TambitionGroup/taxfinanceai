"""WP-17 (TFAI-DEC-R1B-002): the rented home, the vehicle, tolls and parking. The settings with their start, the mileage reports,
the allowance of each month, one ledger instruction per month and three workpapers. Schema head 52. Reversible."""
from pathlib import Path

from django.db import migrations

BASE = (Path(__file__).resolve().parent.parent / "sql" / "office_base.sql").read_text(encoding="utf-8")
MILEAGE = (Path(__file__).resolve().parent.parent / "sql" / "office_mileage.sql").read_text(encoding="utf-8")
RUN = (Path(__file__).resolve().parent.parent / "sql" / "office_run.sql").read_text(encoding="utf-8")
OUT = (Path(__file__).resolve().parent.parent / "sql" / "office_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "office_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0037_invoices")]
    operations = [migrations.RunSQL(sql=[BASE, MILEAGE, RUN, OUT], reverse_sql=[REVERSE])]
