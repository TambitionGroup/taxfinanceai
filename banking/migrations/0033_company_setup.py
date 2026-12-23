"""One-step set-up of a company (OD-080; FSD 1.0 Part B FU-1, FU-2): the scope SETUP of an intake request, what the agent found and
what was decided, one tool and one agent method. Schema head 47. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "company_setup.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "company_setup_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0032_inbox_folders")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
