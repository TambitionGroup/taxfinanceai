"""Corrections of the release check TFAI-RR-REL-R1-005 (REL-R1-UPD-001 to -005, -009; FSD 1.0 Part B FU-3, FU-17, FU-18;
decision TFAI-DEC-REL-R1-001).

A reading takes the one-use rule of a file, every movement of a general ledger counts in the check of its balances, the
pages and the printed totals of a reading are checked, an opening balance that is not known is not zero, and dates that
read two ways are refused. Functions and tool descriptions only. Schema head 38. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_upd.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_upd_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0023_rel_r1_use")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
