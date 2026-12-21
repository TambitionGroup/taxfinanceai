"""Release verification TFAI-RR-REL-R1-002 correction (FSD 1.0 Part B FU-17; decision TFAI-DEC-REL-R1-001).

REL-R1-VER-001: an open INCOMPLETE_STATEMENT hold is set aside for an account's month only on established evidence
(an imported statement, a usable period that does not meet the month, a usable currency or last four digits of another
account, or the account a system-raised hold names, with nothing pointing to this account). The reading's record-level
currency (defaulted to CAD), kind and last four digits are host claims and never set a hold aside.
Schema head 35. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_verify.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "rel_r1_verify_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0020_rel_r1_review")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
