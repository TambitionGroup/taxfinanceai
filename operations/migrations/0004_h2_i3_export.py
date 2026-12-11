"""H-2 I-3 (DEV-06G): export to the Owner's Drive (design rev 6 §8, §2.1 EXPORTS root) with REV-021 H2R6-N02
(readback bound to entry, destination, upload generation and current EXPORTS root version)."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "h2_i3_export.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("operations", "0003_rev012"), ("sources", "0006_h2_i2")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
