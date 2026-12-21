"""Release check TFAI-RR-REL-R1-001 corrections (FSD 1.0 Part B FU-17, FU-18; decision TFAI-DEC-REL-R1-001).

REL-R1-REV-001: an open INCOMPLETE_STATEMENT hold that may belong to the account and month keeps the reconciliation
INCOMPLETE (HELD_IMPORT, or HELD_IMPORT_UNATTRIBUTED when nothing shows its account); a hold proven to belong to another
account or period does not. REL-R1-REV-002: an outstanding ledger row that a later export omits is kept, open, until
dispositioned. REL-R1-REV-003: a ledger entry seen only in part by one export is EXCLUDED, never CHANGED.
Schema head 34. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_review.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_review_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0019_wp06_basis")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
