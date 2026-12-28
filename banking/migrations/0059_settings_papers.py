"""Settings from papers, numbers of an account, notices of the CRA, work of the AI in order (TFAI-DEC-NEXT-003, step 4).

R-037, R-051, R-052, R-135, R-136, R-138, R-139: the papers of the company propose the values of the settings with their source; an account keeps its
identity when its number changes; a letter of the CRA becomes a notice and a to-do after a person confirmed it. Schema head 73.
"""

from pathlib import Path

from django.db import migrations

BASE = (Path(__file__).resolve().parent.parent / "sql" / "papers_base.sql").read_text(encoding="utf-8")
RUN = (Path(__file__).resolve().parent.parent / "sql" / "papers_run.sql").read_text(encoding="utf-8")
OUT = (Path(__file__).resolve().parent.parent / "sql" / "papers_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "papers_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0058_inbox_change")]
    operations = [migrations.RunSQL(sql=[BASE, RUN, OUT], reverse_sql=[REVERSE])]
