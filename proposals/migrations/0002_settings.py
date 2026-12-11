"""B-18 profile stale flags (material hash) and settings change requests."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "b18_settings.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("proposals", "0001_proposals"), ("proposals", "0002_s03r_corrections"), ("skills", "0003_handoff"), ("workpapers", "0002_checklist"),
                    ("workspace", "0001_workspace"), ("api", "0002_b11a_maintenance")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
