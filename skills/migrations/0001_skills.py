"""B-10 Skill templates, versions, activation, provider policy, tasks, guarded runs."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "b10_skills.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("workspace", "0001_workspace"), ("api", "0002_b11a_maintenance")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
