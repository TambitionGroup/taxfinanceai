"""WP-13 (TFAI-DEC-R1B-002): invoices. The register of both sides, the compliance check, the matching with the ledger and the
bank, the answers of the user, corrections and the two register reports. Schema head 51. Reversible."""
from pathlib import Path

from django.db import migrations

BASE = (Path(__file__).resolve().parent.parent / "sql" / "invoice_base.sql").read_text(encoding="utf-8")
MATCH = (Path(__file__).resolve().parent.parent / "sql" / "invoice_match.sql").read_text(encoding="utf-8")
RUN = (Path(__file__).resolve().parent.parent / "sql" / "invoice_run.sql").read_text(encoding="utf-8")
OUT = (Path(__file__).resolve().parent.parent / "sql" / "invoice_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "invoice_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0036_payroll")]
    operations = [migrations.RunSQL(sql=[BASE, MATCH, RUN, OUT], reverse_sql=[REVERSE])]
