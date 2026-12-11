"""REV-026 H2M-B01: the MCP entry step checks the proof after the write fence; key rotation takes the fence."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "r26_mcp_entry.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("api", "0009_r25_mcp_entry")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
