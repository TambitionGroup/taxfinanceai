"""B-16 Skill v2: data-category narrowing in drafts (exact permission delta across versions)."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "b16_skill_v2.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("skills", "0001_skills"), ("delivery", "0001_delivery")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
