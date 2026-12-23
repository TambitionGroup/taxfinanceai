"""Release delta re-check TFAI-RR-REL-R1-003 correction and known issue REL-R1-KI-001 (FSD 1.0 Part B FU-16 to FU-18;
decision TFAI-DEC-REL-R1-001).

REL-R1-DLT-001: only a valid identifier sets an INCOMPLETE_STATEMENT hold aside for an account's month: a currency of
the catalogue, a period that does not end before it starts, and no digits of this account in the reading, confirmed
or not. REL-R1-KI-001: ledger_snapshot_status and intake_run_start take the Ontario calendar day, not the UTC day.
Schema head 36. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_dlt.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_dlt_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0021_rel_r1_verify")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
