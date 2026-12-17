"""WP-09a part 2 call contract (FSD 1.0 FU-33 (b) steps 1 and 5): the sign-in time of the web session for the reset
tools, and writes to a company with an open reset, archive or deletion request refused (E-COMPANY-FROZEN). Reversible:
the reverse restores the WP-01 text."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp09a_api_call.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp01_api_call.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("api", "0012_wp01_api_call"), ("operations", "0015_wp09a_reset")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
