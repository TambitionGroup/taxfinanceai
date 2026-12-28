"""Step 6 of the next version, the Drive of the platform (TFAI-DEC-NEXT-006): the files of the companies whose owner is not the administrator, uploads, the opening of a file through the
server, the release of a paper, storage and the settings of the platform. Everything that opens or costs something is off. Schema head 80."""
from pathlib import Path

from django.db import migrations

SQL = Path(__file__).resolve().parent.parent / "sql"
BASE = (SQL / "store_base.sql").read_text(encoding="utf-8")
RUN = (SQL / "store_run.sql").read_text(encoding="utf-8")
OUT = (SQL / "store_out.sql").read_text(encoding="utf-8")
REVERSE = (SQL / "store_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0065_real_reports")]
    operations = [migrations.RunSQL(sql=[BASE, RUN, OUT], reverse_sql=[REVERSE])]
