"""TFAI-DEC-MVP-DEV-06H package P1: platform-neutral compliance paths (AI_DRIVE_CONNECTOR, OPERATOR_COPY), the
writer-created PROCESSED root, and the phase-1 admission waiver."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "p1_phase1.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("operations", "0009_r16_release_gate"), ("sources", "0006_h2_i2")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
