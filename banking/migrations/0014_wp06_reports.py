"""WP-06 increment A, K3 (FSD 1.0 Part B §21 FU-18; LED-002, LED-010, YIN-007; TFAI-DEC-R1B-001).

The ledger's report exports as dated snapshots: GL detail, AR and AP aging and the chart of accounts, parsed from a
registered ledger CSV with the columns the call names; as-of from the export heading or the call (E-SNAPSHOT-ASOF);
running balance checked; idempotent re-import; the newest as-of current; ledger_snapshot_status with ages and
warnings; the coverage slots of the four kinds delivered. Schema head 28. Reversible until a report of these kinds
exists."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp06_reports.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp06_reports_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0013_wp05_supplier")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
