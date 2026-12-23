"""Correction of the release check TFAI-RR-REL-R1-011 (REL-R1-LBL-001 and -002; FSD 1.0 Part B FU-3, FU-17, FU-18;
decision TFAI-DEC-REL-R1-001).

What a total label says beside its scope is compared; every figure an undated row of a reading prints is compared.
Functions only. Schema head 44. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_lbl.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_lbl_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0029_rel_r1_tck")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
