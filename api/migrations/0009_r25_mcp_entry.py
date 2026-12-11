"""REV-025 advice H2L-N02: the MCP entry step fences before it consumes the proof; channel key status."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "r25_mcp_entry.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("api", "0008_r24_api_dispatch")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
