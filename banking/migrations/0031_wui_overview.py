"""Corrections of the walkthrough as the user (usage issues UL-027 on; FSD 1.0 Part B FU-11, FU-16, FU-17, FU-21).

One overview of a company for the Home page and the AI; the Ontario checklist, the first statement and the pipeline
counts follow the confirmed settings. Functions, one evidence key and the parser
version CSV@4. Schema head 45. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wui_overview.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wui_overview_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0030_rel_r1_lbl")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
