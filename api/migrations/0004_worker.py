"""DEV-06E: Worker sign-in binding and upload authorization (docs/design/TFAI_Worker_Design.md)."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "w01_worker.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("api", "0003_b19_quarantine_call"), ("operations", "0002_export")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
