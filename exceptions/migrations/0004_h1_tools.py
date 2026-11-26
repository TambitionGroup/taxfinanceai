"""Architecture H-1: exception register tool functions and catalogue entries."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "h1_tools.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("exceptions", "0003_s02r_integrity"), ("api", "0001_api_call")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
