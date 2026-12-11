"""B-15 invoice of record, delivery comparisons, deliveries, Owner attestations and their guards."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "b15_delivery.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("workpapers", "0002_checklist"), ("ledger", "0001_ledger")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
