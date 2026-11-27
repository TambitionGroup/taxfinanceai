"""B-20 full export, offboarding and custody status."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "b20_export.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("operations", "0001_quarantine"), ("api", "0003_b19_quarantine_call")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
