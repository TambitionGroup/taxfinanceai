"""First correction of go-live 1, from the test with a real year (TFAI-DEC-NEXT-005).

The PDF "Account Transactions" as Wave prints it, a stopped report read again, the currencies of the Bank of Canada, types of arguments. Schema head 79.
"""

from pathlib import Path

from django.db import migrations

OUT = (Path(__file__).resolve().parent.parent / "sql" / "real_reports_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "real_reports_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0064_papers")]
    operations = [migrations.RunSQL(sql=[OUT], reverse_sql=[REVERSE])]
