"""WP-03 increment A, K3 (FSD 1.0 FU-3; Annex B §4; TFAI-DEC-R1A-002): extraction records and extracted values on the
host path, binding decided by K3, masking, the check set, confirmation, and the usable-value predicate enforced on
workpaper lines and proposal versions. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp03_extraction.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp03_extraction_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("sources", "0008_wp02_intake"), ("proposals", "0006_wp01_settings_rendition"),
                    ("workpapers", "0002_checklist"), ("skills", "0005_r14_manual_result")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
