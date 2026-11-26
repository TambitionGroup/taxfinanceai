"""REV-CHATGPT-009 S02R-01/S02R-07: subject types fail closed, evidence_refs keys,
assignee eligibility, insert without resolution metadata, immutable id."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "b08_s02r.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("exceptions", "0002_rls")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
