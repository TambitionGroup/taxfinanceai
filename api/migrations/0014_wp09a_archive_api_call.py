"""WP-09a part 2 call contract, increment D2 (FSD 1.0 FU-33 (c)): writes to an archived company refused
(E-COMPANY-ARCHIVED) as writes to a frozen one are (E-COMPANY-FROZEN). Reversible: the reverse restores the increment
D1 text."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp09a_archive_api_call.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp09a_api_call.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("api", "0013_wp09a_api_call"), ("operations", "0016_wp09a_reset_execute")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
