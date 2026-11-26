"""B-14 Ontario CCPC/HST evidence checklist (shipped items, computed on request)."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "b14_checklist.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("workpapers", "0001_workpapers")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
