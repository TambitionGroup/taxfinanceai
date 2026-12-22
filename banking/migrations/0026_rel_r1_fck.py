"""Corrections of the release check TFAI-RR-REL-R1-007 (REL-R1-FCK-001 to -003; FSD 1.0 Part B FU-3, FU-17, FU-18;
decision TFAI-DEC-REL-R1-001).

A printed total is checked against the rows that its own words name, never against any sum that happens to fit; every
refusal of a closing balance names its account; a line that claims another period leaves the dates open in any spelling.
Functions and tool descriptions only. Schema head 40. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_fck.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_fck_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0025_rel_r1_fix")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
