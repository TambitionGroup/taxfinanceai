"""Corrections of the release check TFAI-RR-REL-R1-008 (REL-R1-RCK-001 and -002; FSD 1.0 Part B FU-3, FU-17, FU-18;
decision TFAI-DEC-REL-R1-001).

What a total row says it is the total of comes before the account of its row; a line above the rows names the period only
when it says nothing else that could be a date. Functions only. Schema head 41. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_rck.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_rck_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0026_rel_r1_fck")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
