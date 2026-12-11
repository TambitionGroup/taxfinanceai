"""REV-023 corrections (TFAI-MVP-REV-CHATGPT-023): fence before binding, operation-bound compliance, bound EXPORTS
generation, deployment-bound drill execution."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "h2_r23_corrections.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("operations", "0006_h2_r22_corrections")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
