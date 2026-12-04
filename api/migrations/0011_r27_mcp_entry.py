"""REV-027 H2M-B01: the MCP entry step requires READ COMMITTED and reads the key with FOR SHARE."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "r27_mcp_entry.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("api", "0010_r26_mcp_entry")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
