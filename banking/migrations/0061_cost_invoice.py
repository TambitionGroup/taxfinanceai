"""A cost of the home or the vehicle that becomes an invoice keeps its share (TFAI-DEC-NEXT-004, step 5; limit 39 of step 4).

R-081, R-084, R-085: the kind of the cost, the part of the company and who paid it go over to the invoice; what differs needs a reason. Schema head 75.
"""

from pathlib import Path

from django.db import migrations

OUT = (Path(__file__).resolve().parent.parent / "sql" / "cost_invoice_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "cost_invoice_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0060_client_year_papers")]
    operations = [migrations.RunSQL(sql=[OUT], reverse_sql=[REVERSE])]
