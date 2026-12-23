"""WP-06 increment C, K3 (FSD 1.0 Part B §21 FU-18; LED-005; TFAI-DEC-R1B-001).

ledger_compare: the entries added, removed and changed between two journal exports of the designated ledger, by
entry identity; an added entry carrying a posting attestation is explained, any other difference is
UNEXPECTED_LEDGER_CHANGE (MEDIUM), accepted by the user with exception_resolve; the same change seen again keeps its
exception; nothing in either snapshot is changed. Schema head 30. Reversible until a comparison exists."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp06_compare.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp06_compare_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0015_wp06_coa")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
