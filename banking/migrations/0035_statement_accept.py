"""A bank or card statement read twice alike and in balance is used without the user's confirmation (OD-109); a statement
that begins on the day the previous one ended continues it (UL-068). Schema head 49. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "statement_accept.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "statement_accept_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0034_inbox_private")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
