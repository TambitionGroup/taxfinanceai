"""WP-12 (TFAI-DEC-R1B-002): files written into the Owner's Google Drive, the output folders, the temporary requirements and
the event log. Schema head 50. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "drive_output.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "drive_output_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0035_statement_accept")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
