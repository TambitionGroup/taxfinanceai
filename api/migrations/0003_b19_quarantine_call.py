"""B-19: quarantine allowlist in the H-1 call contract."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "b19_quarantine_call.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("api", "0002_b11a_maintenance"), ("operations", "0001_quarantine")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
