"""REV-016 R16-B01: the release gate requires recoverable every evidence snapshot the release checks relied on."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "r16_release_gate.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("operations", "0008_h2_r24_corrections"), ("sources", "0006_h2_i2")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
