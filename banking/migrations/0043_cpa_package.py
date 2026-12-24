"""WP-16 (TFAI-DEC-R1B-002): the working papers of 40-CPA-Worksheets, the T2 draft, the comparison with the filed return, the CPA package
and the archive of a closed year. Schema head 57. Reversible while no answer, package or working paper exists."""
from pathlib import Path

from django.db import migrations

BASE = (Path(__file__).resolve().parent.parent / "sql" / "cpa_base.sql").read_text(encoding="utf-8")
RUN = (Path(__file__).resolve().parent.parent / "sql" / "cpa_run.sql").read_text(encoding="utf-8")
OUT = (Path(__file__).resolve().parent.parent / "sql" / "cpa_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "cpa_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0042_corp_reports")]
    operations = [migrations.RunSQL(sql=[BASE, RUN, OUT], reverse_sql=[REVERSE])]
