"""WP-09a recovery, increment B (FSD 1.0 FU-8, FU-33 (b) step 3; TFAI-BDR-S3-001 §§9 to 11; OPS-015): the restore
attempt table (one attempt per database, ever) and the functions the Operator recovery tool (operations/recover.py,
manage.py tfai_recover) calls on a fresh isolated target: target_state and restore_report read through tfai_bk_owner;
restore_begin, restore_prepare, restore_load, restore_finish and restore_failed run as the release table owner. No
change to the tables of the release; schema head stays 7. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp09a_restore.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp09a_restore_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("operations", "0012_wp09a_backup")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
