"""From the Inbox to the reconciliation in every format (REL-R1-USE-001 to -004; FSD 1.0 Part B FU-2, FU-3, FU-17, FU-18;
decision TFAI-DEC-REL-R1-001).

snapshot_import, ledger_report_import and trial_balance_import also take a CSV the automation agent registered and no
statement was imported from; statement_import refuses a CSV a ledger import has used. The two report imports also take a
confirmed reading of a PDF, and the CSV layouts of other ledgers; a general ledger report feeds the reconciliation. Schema
head 37. Reversible while no report was imported from a reading and no ACCOUNT_LINES snapshot exists."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_use.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_use_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0022_rel_r1_dlt")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
