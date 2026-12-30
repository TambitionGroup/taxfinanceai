"""Step 6 of the next version, the platform (TFAI-DEC-NEXT-006): the files of the companies whose owner is not the administrator, uploads, the opening of a file through the server,
the release of a paper, storage and the settings of the platform; registration without an invitation, messages, leaving with every file, another CPA; the AI that the platform calls
itself, with its limits and costs; the areas Banking, CRA, tax slips and company documents; one company restored alone from a backup set. Everything that opens or costs something is off. Schema head 81."""
from pathlib import Path

from django.db import migrations

BASE = (Path(__file__).resolve().parent.parent / "sql" / "store_base.sql").read_text(encoding="utf-8")
PEOPLE = (Path(__file__).resolve().parent.parent / "sql" / "people_base.sql").read_text(encoding="utf-8")
AI = (Path(__file__).resolve().parent.parent / "sql" / "ai_base.sql").read_text(encoding="utf-8")
RUN = (Path(__file__).resolve().parent.parent / "sql" / "store_run.sql").read_text(encoding="utf-8")
PEOPLE_RUN = (Path(__file__).resolve().parent.parent / "sql" / "people_run.sql").read_text(encoding="utf-8")
AI_RUN = (Path(__file__).resolve().parent.parent / "sql" / "ai_run.sql").read_text(encoding="utf-8")
AREA_RUN = (Path(__file__).resolve().parent.parent / "sql" / "area_run.sql").read_text(encoding="utf-8")
OUT = (Path(__file__).resolve().parent.parent / "sql" / "store_out.sql").read_text(encoding="utf-8")
COMPANY = (Path(__file__).resolve().parent.parent / "sql" / "company_restore.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "store_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0066_real_year")]
    operations = [migrations.RunSQL(sql=[BASE, PEOPLE, AI, RUN, PEOPLE_RUN, AI_RUN, AREA_RUN, OUT, COMPANY], reverse_sql=[REVERSE])]
