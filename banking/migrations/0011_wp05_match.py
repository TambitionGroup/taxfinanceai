"""WP-05 increment C, K3 (FSD 1.0 Part B FU-17, Annex B §20; BNK-006, BNK-008, BNK-009; TFAI-DEC-R1B-001).

The reconciliation run of one account and month: passes Exact, Reference, One-to-many, Transfers and Tolerance, then
MATCH_DIFFERENCE, TIMING_DIFFERENCE, BANK_ONLY and LEDGER_ONLY; append-only decisions through match_resolve; reruns
keep confirmed items. Schema head 25. Reversible until a run exists."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp05_match.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp05_match_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0010_wp05_classify")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
