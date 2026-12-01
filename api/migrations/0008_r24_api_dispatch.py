"""REV-024 H2I-B07: channel-specific entry steps; the Worker's grant proof for the MCP channel."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "r24_api_dispatch.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("api", "0007_r23_api_dispatch"), ("operations", "0008_h2_r24_corrections")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
