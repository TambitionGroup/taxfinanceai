"""WP-05 increment A, K3 (FSD 1.0 Part B FU-17, Annex B §20; BNK-002, BNK-004; TFAI-DEC-R1B-001).

The company's versioned reconciliation rules (tolerance per currency, materiality, FX rate rules, each account's ledger
account code); the statement chain checks STATEMENT_CHANGED and STATEMENT_OVERLAP; a PDF statement's confirmed reading
imported as a statement; an import without a closing balance held as INCOMPLETE_STATEMENT. Schema head 23. Reversible
until rules or a statement from a reading exist."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp05_chain.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp05_chain_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0008_wp04_source_version")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
