"""WP-04 increment G, K3 (FSD 1.0 Part B FU-5, FU-16 §19, FU-21; YIN-001, YIN-003; TFAI-DEC-R1B-001).

A corrected file uploaded under the file name of an earlier one is a new version of that source (identity CHANGED,
R0 H-2 custody). Its reading may supersede the ACTIVE reading of the version it replaces; the dependency walk then
flags the results that rest on the replaced values STALE, and a passing correction resolves the check exceptions of
the readings it supersedes on either version. Schema head 22. Reversible: readings already recorded keep their
supersession."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp04_source_version.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp04_source_version_reverse.sql").read_text(
    encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0007_wp04_year_status")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
