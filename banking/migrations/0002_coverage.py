"""B-12 statement coverage check; evidence-reference key registry."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "b12_coverage.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0001_banking"), ("skills", "0001_skills"),
                    ("proposals", "0002_s03r_corrections")]  # S03R before every later redefinition
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
