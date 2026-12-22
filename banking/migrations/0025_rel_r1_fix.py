"""Corrections of the release check TFAI-RR-REL-R1-006 (REL-R1-FIX-001 to -003; FSD 1.0 Part B FU-3, FU-17, FU-18;
decision TFAI-DEC-REL-R1-001).

Every total a ledger report prints is checked where it stands, a printed 0.00 included; the refusal of a closing balance
names its row; only a line that names the period of an export says how its dates read. Functions and tool descriptions
only. Schema head 39. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_fix.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_fix_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0024_rel_r1_upd")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
