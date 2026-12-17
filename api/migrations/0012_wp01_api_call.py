"""WP-01 call contract (FSD 1.0 GATE-006, FU-27 item 4): declared tool parameters (E-PARAM-UNKNOWN) and the rule ID
with a refusal. Reversible: the reverse restores the REV-023 text."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp01_api_call.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp01_api_call_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("api", "0011_r27_mcp_entry"), ("proposals", "0003_wp01_field_rules")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
