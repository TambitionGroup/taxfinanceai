"""Correction of the release check TFAI-RR-REL-R1-010 (REL-R1-TCK-001; FSD 1.0 Part B FU-3, FU-17, FU-18;
decision TFAI-DEC-REL-R1-001).

A total row is accepted only when every word of its label is read and its cells agree.
Functions only. Schema head 43. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_tck.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_tck_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0028_rel_r1_nck")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
