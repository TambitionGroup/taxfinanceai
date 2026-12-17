"""WP-01 CPA authorization record (FSD 1.0 FU-23, FU-35; OD-052, OD-070; SET-013, SET-014): a company record with
versions and history, its list, and a draft from the product template. No decision reads it. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp01_cpa_authorization.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp01_cpa_authorization_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("proposals", "0004_wp01_settings")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
