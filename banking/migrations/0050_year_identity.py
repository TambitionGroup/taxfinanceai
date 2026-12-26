"""TFAI-DEC-NEXT-002, step 3 of the next version (TFAI-NVR-002, OD-150, R-162, R-181, R-099, R-100, R-102, R-103): a fiscal year is named by the
year in which it begins, and every record points to its identity and not to its name. The outputs, their folders in Drive and the numbers kept
beside checks follow the new name; a recorded T2 or GST/HST return names its year by the last day. The review of a year, once a year, with the
points that are still open; the states Open, Reviewed, Filed and Closed. The way back gives
the years their old names again; it is refused while a review is recorded or two sent years end in one calendar year."""
from pathlib import Path

from django.db import migrations

BASE = (Path(__file__).resolve().parent.parent / "sql" / "year_base.sql").read_text(encoding="utf-8")
STATE = (Path(__file__).resolve().parent.parent / "sql" / "year_state.sql").read_text(encoding="utf-8")
OUT = (Path(__file__).resolve().parent.parent / "sql" / "year_out.sql").read_text(encoding="utf-8")
MOVE = (Path(__file__).resolve().parent.parent / "sql" / "year_move.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "year_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0049_ledger_book")]
    operations = [migrations.RunSQL(sql=[BASE, STATE, OUT, MOVE], reverse_sql=[REVERSE])]
