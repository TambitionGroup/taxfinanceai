"""B-08: exception register RLS, column grants, transition trigger."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "b08_exceptions.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("exceptions", "0001_initial"), ("tenancy", "0010_c01_membership_identity")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
