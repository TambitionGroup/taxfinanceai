"""Ledger exports from the Drive intake (REL-R1-USE-001; FSD 1.0 Part B FU-2, FU-17, FU-18; decision TFAI-DEC-REL-R1-001).

snapshot_import, ledger_report_import and trial_balance_import also take a CSV the automation agent registered and no
statement was imported from; statement_import refuses a CSV a ledger import has used. Schema head 37. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_use.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_use_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0022_rel_r1_dlt")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
