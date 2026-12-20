"""WP-06 increment B, K3 (FSD 1.0 Part B §21 FU-18; LED-009, YIN-007; TFAI-DEC-R1B-001).

The account map from the newest chart-of-accounts export with GIFI codes (the export's, or the user's with a reason);
coa_map_get with the GIFI coverage; once a map exists every proposal version and posting instruction names only
mapped, active accounts (E-ACCOUNT-UNMAPPED, nothing created); WP-05 supplier proposals use the map. Schema head 29.
Reversible until the user sets a GIFI code."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp06_coa.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp06_coa_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0014_wp06_reports")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
