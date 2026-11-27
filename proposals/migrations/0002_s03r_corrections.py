"""Corrections for TFAI-MVP-REV-CHATGPT-011 (S03R-01…S03R-07)."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "s03r_corrections.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("proposals", "0001_proposals"), ("ledger", "0001_ledger"), ("skills", "0001_skills"),
                    ("banking", "0001_banking"), ("sources", "0004_h1_tools"), ("api", "0002_b11a_maintenance"),
                    ("workspace", "0001_workspace")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
