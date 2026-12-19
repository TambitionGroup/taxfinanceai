"""WP-03 increment F1, K3 (FSD 1.0 FU-11 item 0, FU-3 item 2, FU-21, FU-32 item 5; INT-015, EXC-005, NFR-021;
TFAI-DEC-R1A-002).

The K3 side of the three WP-03 web views: the web channel's tool list gains extraction_get, extraction_confirm,
exception_list, workpaper_list, workpaper_get and figure_trace, and extraction_get lists the records whose values wait
for the user's confirmation (review NEEDS_CONFIRMATION). Schema head 16. Stores nothing; always reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp03_web.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp03_web_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("sources", "0013_wp03_formats")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
