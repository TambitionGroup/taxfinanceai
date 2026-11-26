"""B-05 banking tables, RLS, triggers and tool functions (Architecture H-1)."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "b05_banking.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("sources", "0004_h1_tools"), ("exceptions", "0004_h1_tools"), ("core", "0002_currency_seed")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
