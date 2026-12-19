"""WP-03 increment B, K3 (FSD 1.0 FU-3 item 4, FU-25 item 5; Annex B §4 PARSER path; TFAI-DEC-R1A-002): the text of
a text original is stored masked, never verbatim (closes WP01-REV-001); the CSV parser registry; PARSER records written
by the statement and ledger imports; BNK-003 statement checks with BALANCE_MISMATCH and CONTINUITY_GAP. Reversible
while no PARSER record exists."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp03_parser.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp03_parser_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("sources", "0009_wp03_extraction")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
