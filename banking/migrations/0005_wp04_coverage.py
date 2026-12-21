"""WP-04 increment C, K3 (FSD 1.0 Part B FU-5, FU-16; Annex B §6, §19; YIN-002, YIN-005; TFAI-DEC-R1B-001).

Expected documents derived from the accepted settings and the fiscal periods, slot states, gap exceptions raised and
resolved when an intake run closes or a slot is marked, the coverage report with the pipeline counts, and the company
knowledge. Tools coverage_report, expected_document_mark, knowledge_regenerate, knowledge_get. Schema head 19.
Reversible while no mark, knowledge version or gap exception exists."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp04_coverage.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp04_coverage_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0004_wp04_intake_runs")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
