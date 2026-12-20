"""WP-03 increment C, K3 (FSD 1.0 FU-15; Annex B §18; CORE-006, CORE-007, CORE-009, SKL-009, EXC-008, NFR-007;
TFAI-DEC-R1A-002): the dependency graph (tfai_dependency, tfai_dep_consumer) written by triggers on the consumer
tables, propagation from the producer tables, tfai_dep_check at approval and posting instructions, the dependency
state in the DRAFT workpaper export, and the dependency_status tool. Existing consumers get their edges. Reversible
while every consumer version is CURRENT and no reconfirmation was required by a dependency change."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp03_dependency.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp03_dependency_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("sources", "0010_wp03_parser")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
