"""H-2 I-4 (DEV-06G): deployment hardening (design rev 6 §9 H-01…H-07) and independent backup coverage (§10)."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "h2_i4_hardening.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("api", "0004_worker"), ("operations", "0004_h2_i3_export"), ("sources", "0006_h2_i2")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
