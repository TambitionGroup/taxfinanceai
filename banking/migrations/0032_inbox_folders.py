"""The folders of the Inbox (OD-079; FSD 1.0 Part B FU-2): the folder of each listed file, with the year and the kind of
document read from its name as a hint. One column and functions. Schema head 46. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "inbox_folders.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "inbox_folders_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0031_wui_overview")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
