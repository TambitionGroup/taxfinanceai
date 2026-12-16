"""WP-01 company settings rendition (FSD 1.0 FU-28; OPS-014): the rendition text of the accepted settings version
and the Operator functions of the Owner-run Google Doc writer. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp01_settings_rendition.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp01_settings_rendition_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("proposals", "0005_wp01_cpa_authorization")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
