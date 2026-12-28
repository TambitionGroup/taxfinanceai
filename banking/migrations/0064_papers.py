"""The CPA papers of a fiscal year and the T2 draft (TFAI-DEC-NEXT-004, step 5; design section 12).

R-093 to R-098, R-176 to R-179: the list of papers with the reason of each entry, the twelve papers and the further ones, the letters with their places,
the return with its schedules beside the filed one, the reasons of its differences. Schema head 78.
"""

from pathlib import Path

from django.db import migrations

BASE = (Path(__file__).resolve().parent.parent / "sql" / "cpaset_base.sql").read_text(encoding="utf-8")
PAPERS = (Path(__file__).resolve().parent.parent / "sql" / "cpaset_papers.sql").read_text(encoding="utf-8")
T2 = (Path(__file__).resolve().parent.parent / "sql" / "cpaset_t2.sql").read_text(encoding="utf-8")
OUT = (Path(__file__).resolve().parent.parent / "sql" / "cpaset_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "cpaset_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0063_reconcile")]
    operations = [migrations.RunSQL(sql=[BASE, PAPERS, T2, OUT], reverse_sql=[REVERSE])]
