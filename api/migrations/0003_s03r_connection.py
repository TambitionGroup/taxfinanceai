"""REV-013 S03R-07: the call contract records the authenticated logical connection."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "s03r_api_call.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("api", "0002_b11a_maintenance")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
