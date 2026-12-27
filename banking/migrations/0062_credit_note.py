"""Credit notes and invoices that the ledger holds in parts (TFAI-DEC-NEXT-004, step 5).

R-091, acceptance criterion 11.10: both agree by their sums, at the bank and in the ledger. Schema head 76.
"""

from pathlib import Path

from django.db import migrations

OUT = (Path(__file__).resolve().parent.parent / "sql" / "credit_note_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "credit_note_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0061_cost_invoice")]
    operations = [migrations.RunSQL(sql=[OUT], reverse_sql=[REVERSE])]
