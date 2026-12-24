"""WP-10 (TFAI-DEC-R1B-002): after a verified correction in the ledger the next reconciliation matches the bank line with the new entry.
Reversible; one function changes, no data."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "rerun_match.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "rerun_match_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0045_recovery")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
