"""WP-05 increment F, K3 (FSD 1.0 Part B §22 FU-19; AP-001, AP-002, AP-003, AP-006, PAY-010; TFAI-DEC-R1B-001).

Supplier documents from confirmed bill and receipt readings: totals check, duplicate findings, the nine classes with
the payer from the payment evidence, proposals through R0 proposal_create with trial-balance accounts, and the
UNRESOLVED_REMUNERATION flag on documents and statement lines. Schema head 27. Reversible until a supplier document
exists."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp05_supplier.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp05_supplier_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0012_wp05_report")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
