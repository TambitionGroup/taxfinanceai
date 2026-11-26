"""B-07 ledger snapshots and rows, readback evaluation, reconcile, and their guards."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "b07_ledger.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("proposals", "0001_proposals")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
