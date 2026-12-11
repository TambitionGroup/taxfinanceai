"""REV-022 corrections (TFAI-MVP-REV-CHATGPT-022, H2I-B01 to H2I-B08)."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "h2_r22_corrections.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("operations", "0005_h2_i5_admission")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
