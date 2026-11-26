"""Architecture H-1: source tool functions, extracted-text table, SQL scan rules."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "h1_tools.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("sources", "0003_s02r_integrity"), ("exceptions", "0004_h1_tools"), ("api", "0001_api_call")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
