"""WP-04 increment A, K3 (FSD 1.0 Part B FU-5; Annex B §6, §19, §23; TAX-002, YIN-009; TFAI-DEC-R1B-001).

Fiscal periods as data: tfai_fiscal_period derived from the ACCEPTED company settings in the same transaction (no
overlap: exclusion constraint with btree_gist), attribution of a date to its period, the FINALIZED lock helper, and the
read tool fiscal_period_list. Existing companies get their rows from their accepted settings. Schema head 17.
Reversible while no period was finalized or withdrawn."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp04_periods.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp04_periods_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0002_coverage"), ("sources", "0014_wp03_web")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
