"""WP-05 increment E, K3 (FSD 1.0 Part B FU-17, Annex B §20; BNK-010, BNK-014; TFAI-DEC-R1B-001).

reconciliation_report: statement and ledger balances, result classes, timing, bank-only and ledger-only items, the FX
section and the unexplained difference; COMPLETE, INCOMPLETE or STALE. The close checklist's RECONCILIATION item is
filled from it month by month. Schema head 26. Stores nothing, so always reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp05_report.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp05_report_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0011_wp05_match")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
