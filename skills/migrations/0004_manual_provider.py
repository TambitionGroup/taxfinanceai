"""B-23 manual AI provider (docs/design/TFAI_B23_Manual_Provider_Spec.md)."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "b23_manual_provider.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("skills", "0003_handoff"), ("api", "0004_worker")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
