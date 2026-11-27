"""B-17 task checkpoints, Owner provider switch, epoch guard and revalidation of unverified items."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "b17_handoff.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("skills", "0002_skill_v2")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
