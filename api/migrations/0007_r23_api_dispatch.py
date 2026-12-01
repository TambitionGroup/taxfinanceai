"""REV-023 H2I-B06/B07/B08, H2J-B01: channel entry points, one dispatcher without a channel argument, the
authorization linearization point."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "r23_api_dispatch.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("api", "0006_r22_api_dispatch"), ("operations", "0007_h2_r23_corrections")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
