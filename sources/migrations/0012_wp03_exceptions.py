"""WP-03 increment D1, K3 (FSD 1.0 FU-21, FU-25 item 5; Annex B §24; EXC-001, EXC-002, EXC-003, EXC-004, EXC-005;
TFAI-DEC-R1A-002): risk floors and the company's thresholds applied at every raise, next-review defaults, the
user's disposition of a check exception, resolution only by a superseding event (a passing extraction, the institution's
balance confirmation, a statement that fills a gap), the TFAI-CHK-2 document and currency checks, the dependency scope
of an exception through the whole FU-15 graph, and the completion state (COMPLETED_WITH_EXCEPTIONS) of a consumer.
Reversible while no threshold, disposition or exception of the new codes and subjects exists."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp03_exceptions.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp03_exceptions_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("sources", "0011_wp03_dependency")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
