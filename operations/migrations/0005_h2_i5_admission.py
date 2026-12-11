"""H-2 I-5 (DEV-06G): data-class gate (§4.2), recovery drill (§11.1), compliance (§11.2), deployment record and
real-data admission (§11.3), web approval sessions and the call channel (§13); REV-021 H2R6-N03."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "h2_i5_admission.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("operations", "0004_h2_i3_export"), ("api", "0005_h2_i4_hardening")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
