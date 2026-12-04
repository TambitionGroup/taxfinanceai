"""REV-014 R14-B01: a manual response is bound and audited only by the initiating user on the initiating connection
of a live run; the core takes a manual run's output from the eligible bound source itself."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "r14_manual_result.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("skills", "0004_manual_provider")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
