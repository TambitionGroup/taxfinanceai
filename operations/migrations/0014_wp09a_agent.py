"""WP-09a increment C, K3 side (FSD 1.0 FU-1 signed agent requests, FU-7; TFAI-BDR-S3-001 §§2, 4 and 9; OPS-009): the
agent key (tfai_agent_secret, CREDENTIAL class) and nonce tables, the FU-1 check public.tfai_agent_check (owner
tfai_svc), the five backup tools as signed entry points tfai_bk.agent_backup_* for the tfai_backup login (which loses
the five internal functions), the Operator function tfai_bk.agent_register with its one-time registration code, and
schema head 8. Reversible until the backup history records a refused call."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp09a_agent.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp09a_agent_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("operations", "0013_wp09a_restore")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
