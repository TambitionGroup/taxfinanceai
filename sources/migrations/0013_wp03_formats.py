"""WP-03 increment E1, K3 (FSD 1.0 FU-3 items 1 and 4, FU-25 (1); INT-017; Annex B §4 "PARSER path"; NFR-020;
TFAI-DEC-R1A-002).

The formats the agent reads: the text of an agent CSV or TXT source (agent_parse_source: the bytes checked against the
custody copy, the text stored masked), derived sources (ZIP members, e-mail parts and bodies, the CSV of a converted
spreadsheet: evidence class DERIVED, custody binding DERIVED, tfai_derivation), container bounds and outcomes
(tfai_container: CONTAINER_LIMIT, MIME_LIMIT, MIME_MALFORMED, MACRO_PRESENT), the agent's work list, and the full-bytes
path for statement cells that masking changed (parse_request, tfai_parse_cell, parser CSV@2). Schema head 15.
Reversible while no derivation, container, parse request, derived source or CSV@2 record exists."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp03_formats.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp03_formats_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("sources", "0012_wp03_exceptions")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
