"""WP-06 increment E, K3 (FSD 1.0 Part B §21 FU-18, §19 FU-16; LED-004, CLS-001; TFAI-DEC-R1B-001).

cpa_adjustment_record: one adjustment of a CPA report from the confirmed values of its reading, named by its locator.
BOOK: a ledger correction request (increment D, origin CPA_ADJUSTMENT), IDENTIFIED until the next export shows it
exactly (VERIFIED_IN_LEDGER). TAX_ONLY: a line of the tax workpaper the user names, never booked (IN_TAX_WORKPAPER).
The close checklist's AR_AGING, AP_AGING and CPA_ADJUSTMENTS items come from the year-end ledger exports and the
adjustments. Schema head 32. Reversible until an adjustment exists."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp06_cpa.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp06_cpa_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0017_wp06_change")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
