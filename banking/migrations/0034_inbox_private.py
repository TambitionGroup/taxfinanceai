"""Payroll and timesheet folders of the Inbox are not read; two more folder names give a kind (OD-079). Schema head 48.
Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "inbox_private.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "inbox_private_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0033_company_setup")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
