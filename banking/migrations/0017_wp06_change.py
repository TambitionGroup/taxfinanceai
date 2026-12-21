"""WP-06 increment D, K3 (FSD 1.0 Part B §21 FU-18; LED-008, LED-005, BNK-014; TFAI-DEC-R1B-001).

ledger_change_request: the exact ledger change with a memo token TFAI-<8 letters> (OPEN, INSTRUCTED, OBSERVED,
VERIFIED_IN_LEDGER, MISMATCH, CANCELLED); ledger_compare verifies it only when the next export's entry is exactly the
requested one (else CORRECTION_MISMATCH); the reconciliation item it corrects is dispositioned with the comparison as
evidence, and the month's report is not COMPLETE while a request is live. Schema head 31. Reversible until a request
exists."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp06_change.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp06_change_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0016_wp06_compare")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
