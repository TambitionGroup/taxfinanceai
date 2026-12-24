"""WP-09b (TFAI-DEC-R1B-002; TFAI-BDR-S3-001 §11 steps 12 to 17, §12): what a restored database says about itself (configuration,
references to the originals, results computed again, lineage, open outside work, a dry run of the intake, the release of the companies)
and the RESTORE_VERIFIED mark of a drilled backup set. Reversible; nothing but that mark is written."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "recovery.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "recovery_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0044_handoff")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
