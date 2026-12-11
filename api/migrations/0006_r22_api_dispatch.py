"""REV-022 H2I-B06/B07: the call contract with the call channel recorded by the call itself (tfai_api_dispatch)."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "r22_api_dispatch.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("api", "0005_h2_i4_hardening"), ("operations", "0006_h2_r22_corrections")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
