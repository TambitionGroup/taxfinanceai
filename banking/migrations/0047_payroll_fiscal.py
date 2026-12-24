"""TFAI-DEC-R1B-002, Owner requirement of 2026-12-24: payroll reports, files and the Payroll page go by the fiscal year of the company.
Reversible; functions change, no data."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "payroll_fiscal.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "payroll_fiscal_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0046_rerun_match")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
