"""Step 7 of the next version: bookkeeping and invoicing (TFAI-DEC-NEXT-007). Schema head 82.

first_run.sql corrects what the comparison with a filed year showed.
"""
from pathlib import Path

from django.db import migrations

SQL = Path(__file__).resolve().parent.parent / "sql"


def text(name):
    return (SQL / name).read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0067_platform_store")]

    operations = [migrations.RunSQL(sql=[text("first_run.sql"), text("trade_out.sql")], reverse_sql=[text("trade_reverse.sql")])]
