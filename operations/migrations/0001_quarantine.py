"""B-19 company quarantine, release dispositions and checks, freeze guards, blob inventory."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "b19_quarantine.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("tenancy", "0012_b19_restore_state"), ("proposals", "0002_settings"), ("skills", "0003_handoff"),
                    ("ledger", "0001_ledger"), ("api", "0002_b11a_maintenance"), ("delivery", "0001_delivery")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
