"""WP-05 increment B, K3 (FSD 1.0 Part B FU-17, Annex B §20; BNK-005, BNK-011; TFAI-DEC-R1B-001).

Classification of statement lines: the company's versioned description rules, append-only class versions per line
(rule, transfer pairing, the user's confirmation with a reason, or UNRESOLVED), and the worklist's classification part.
Schema head 24. Reversible until classification rules or line classes exist."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp05_classify.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp05_classify_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0009_wp05_chain")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
