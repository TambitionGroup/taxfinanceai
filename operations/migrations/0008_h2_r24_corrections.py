"""REV-024 corrections (TFAI-MVP-REV-CHATGPT-024): channel key, locks before external writes, completion and transfer
serialized with the registry, exact client configuration (schema head 4)."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "h2_r24_corrections.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("operations", "0007_h2_r23_corrections"), ("api", "0007_r23_api_dispatch")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
