"""Corrections of the release check TFAI-RR-REL-R1-009 (REL-R1-NCK-001 and -002; FSD 1.0 Part B FU-3, FU-17, FU-18;
decision TFAI-DEC-REL-R1-001).

Every cell of a total row must say the same or leave it open; a range above the rows needs two days that read one way.
Functions only. Schema head 42. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_nck.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_nck_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0027_rel_r1_rck")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
