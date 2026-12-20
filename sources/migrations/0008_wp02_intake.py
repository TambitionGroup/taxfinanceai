"""WP-02 on-demand intake, K3 (FSD 1.0 FU-1, FU-2, FU-25 (3); TFAI-DEC-R1A-002): agent bindings, root requests, intake
requests and items, agent registration through the signed channel, native export receipts, the wake-up. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp02_intake.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp02_intake_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("sources", "0007_wp01_masking"), ("operations", "0017_wp09a_reset_records"),
                    ("api", "0014_wp09a_archive_api_call")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
