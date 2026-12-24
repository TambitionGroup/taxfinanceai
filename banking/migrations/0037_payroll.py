"""WP-14 (TFAI-DEC-R1B-002): payroll. Employees with the encrypted social insurance number, rate packs, timesheets, the
calculation, pay slips and their way back, remittances, T4 drafts. Schema head 51. Reversible."""
from pathlib import Path

from django.db import migrations

BASE = (Path(__file__).resolve().parent.parent / "sql" / "payroll_base.sql").read_text(encoding="utf-8")
CALC = (Path(__file__).resolve().parent.parent / "sql" / "payroll_calc.sql").read_text(encoding="utf-8")
OUT = (Path(__file__).resolve().parent.parent / "sql" / "payroll_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "payroll_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0036_drive_output")]
    operations = [migrations.RunSQL(sql=[BASE, CALC, OUT], reverse_sql=[REVERSE])]
