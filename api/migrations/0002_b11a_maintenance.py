"""B-11A: writers take the shared backup lock before reading the instance mode; writer company lock (C-01)."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "b11a_maintenance.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("api", "0001_api_call"), ("tenancy", "0011_b11a_maintenance_mode"), ("workspace", "0001_workspace")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
