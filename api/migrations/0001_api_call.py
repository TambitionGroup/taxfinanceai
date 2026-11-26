"""Architecture H-1 call contract: connections, authority matrix, tool catalogue, tfai_api_call."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "h1_api_call.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("tenancy", "0010_c01_membership_identity"), ("sources", "0003_s02r_integrity"),
                    ("exceptions", "0003_s02r_integrity")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
