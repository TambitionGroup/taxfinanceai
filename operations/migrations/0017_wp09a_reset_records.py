"""WP-09a part 2, increment D3 (FSD 1.0 FU-33 (b) steps 3 and 7, (c); FU-11 item 0 status view; OPS-015, OPS-016):
the records of a reset, archive or deletion request outside K3. The restore verification of a request names the
readable copy that verify-company writes beside the set (E-RESET-VERIFY-COPY otherwise); the end of a request queues
its Daily Log entry, which K4 appends to the Owner's Daily Log and acknowledges through two signed tools
(agent_daily_log_next, agent_daily_log_ack); the status tool backup_status shows the backup sets and the reset log.
Reversible until the Daily Log queue holds an entry."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp09a_reset_records.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp09a_reset_records_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("operations", "0016_wp09a_reset_execute"), ("api", "0014_wp09a_archive_api_call")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
