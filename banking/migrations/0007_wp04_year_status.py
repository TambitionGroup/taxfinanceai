"""WP-04 increment E, K3 (FSD 1.0 Part B FU-16 §19; CLS-001; TFAI-DEC-R1B-001).

The year status of a fiscal period (OPEN, INTAKE_COMPLETE, RECONCILED, CPA_PACKAGE_READY, FINALIZED) as an
append-only history of transitions, and the close checklist of a period or a month: coverage, each bank and card
reconciliation, the opening baseline, the year-end trial balance, AR and AP aging, the CPA adjustments and package,
and the open HIGH and CRITICAL exceptions. Items of later packets read NOT_YET_AVAILABLE and keep the transitions
that need them refused. Tools close_checklist and year_status_transition. Schema head 21. Reversible while no
transition exists."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp04_year_status.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp04_year_status_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0006_wp04_reference")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
