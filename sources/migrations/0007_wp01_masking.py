"""WP-01 account numbers and tax identifiers (FSD 1.0 FU-3 item 5; NFR-020): masking with separators, BN15 kept,
statement import by the account's last four digits with E-ACCOUNT-AMBIGUOUS, and masked exception text. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp01_masking.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp01_masking_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("sources", "0006_h2_i2"), ("exceptions", "0004_h1_tools"), ("banking", "0002_coverage"),
                    ("proposals", "0006_wp01_settings_rendition")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
