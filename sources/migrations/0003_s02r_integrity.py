"""REV-CHATGPT-009 S02R-01/S02R-07: derived-text composite FK, identity consistency,
one-dimension transitions, SOURCE exception subject validation."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "b04_s02r.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("sources", "0002_rls"), ("exceptions", "0002_rls")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
