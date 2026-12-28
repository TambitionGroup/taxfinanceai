"""Second correction of go-live 1, from the work with a real year (TFAI-DEC-NEXT-005).

What holds a year open, the roles of accounts of the ledger, the information returns, numbers that come back each year, sellers without a Latin name, invoices without a question accepted from one list, CRA codes without a chart of accounts. Schema head 80.
"""

from pathlib import Path

from django.db import migrations

OUT = (Path(__file__).resolve().parent.parent / "sql" / "real_year_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "real_year_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0065_real_reports")]
    operations = [migrations.RunSQL(sql=[OUT], reverse_sql=[REVERSE])]
