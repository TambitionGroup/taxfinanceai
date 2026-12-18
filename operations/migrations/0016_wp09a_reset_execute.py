"""WP-09a part 2, increment D2 (FSD 1.0 FU-33 (b) step 6 and (c); OPS-015, OPS-016, NFR-013): the execution of a
confirmed reset, archive or deletion request, written after the gate G part 2 evidence of steps 1 to 5 (RB-DV-001).
The executor tfai_bk.reset_execute clears, in the confirming transaction and after the stale check, exactly the rows of
the verified snapshot; the guards of the company tables refuse every other DELETE as before. Archive (read-only,
listed on request) and the deletion's tombstone (state DELETED). Reversible until the reset log holds a row."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp09a_reset_execute.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp09a_reset_execute_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("operations", "0015_wp09a_reset"), ("api", "0013_wp09a_api_call")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
