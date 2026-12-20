"""WP-03 increment D, K3 (FSD 1.0 FU-21, FU-25 item 5, FU-32; Annex B §24; EXC-001, EXC-002, EXC-003, EXC-004,
EXC-005, NFR-021, DOC-005; TFAI-DEC-R1A-002).

D1 (wp03_exceptions.sql): risk floors and the company's thresholds applied at every raise, next-review defaults, the
user's disposition of a check exception, resolution only by a superseding event (a passing extraction, the institution's
balance confirmation, a statement that fills a gap), the TFAI-CHK-2 document and currency checks, the dependency scope
of an exception through the whole FU-15 graph, and the completion state (COMPLETED_WITH_EXCEPTIONS) of a consumer.
Reversible while no threshold, disposition or exception of the new codes and subjects exists.

D2 (wp03_trace.sql): the figure trace store, written for every workpaper line and backfilled; E-TRACE-MISSING in the
DRAFT workpaper export; the chain from a figure to the source document and its custody copy; the figure_trace tool.
Its reverse is not refused: the traces are derived from the lines and rebuilt when the migration is applied again."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp03_exceptions.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp03_exceptions_reverse.sql").read_text(encoding="utf-8")
TRACE = (Path(__file__).resolve().parent.parent / "sql" / "wp03_trace.sql").read_text(encoding="utf-8")
TRACE_REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp03_trace_reverse.sql").read_text(encoding="utf-8")

class Migration(migrations.Migration):
    dependencies = [("sources", "0011_wp03_dependency")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE]),
                  migrations.RunSQL(sql=[TRACE], reverse_sql=[TRACE_REVERSE])]
