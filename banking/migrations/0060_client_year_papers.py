"""Papers of a calendar year for the client, and the name of the first year to process (TFAI-DEC-NEXT-003, step 4; limits 33 and 37 of step 3).

R-138, R-162: the drafts of T4, T4A and T5 reach the client's 99-From-CPA with the files of the fiscal year that holds their 31 December; the first year to
process is named by the year in which it begins. Schema head 74.
"""

from pathlib import Path

from django.db import migrations

OUT = (Path(__file__).resolve().parent.parent / "sql" / "client_papers_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "client_papers_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0059_settings_papers")]
    operations = [migrations.RunSQL(sql=[OUT], reverse_sql=[REVERSE])]
