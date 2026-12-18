"""WP-09a part 2, increment D1 (FSD 1.0 FU-33 (b) steps 1 to 5 and the stale check of step 6; OPS-015; TFAI-BDR-S3-001
§§3, 4 and 11): the reset, archive and deletion request of one company and its append-only log, the freeze of the
company's writes, the snapshot recorded by the K4 night (tfai_bk.begin), the Operator's restore verification
(tfai_bk.reset_verify, tfai_bk.reset_abort), the five reset tools of S12 (web app only) and schema head 9. Nothing is
cleared: a confirmed request ends CONFIRMED with "cleared": false. Reversible until the reset log holds a row."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp09a_reset.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp09a_reset_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("operations", "0014_wp09a_agent"), ("proposals", "0004_wp01_settings")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
