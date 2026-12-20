"""WP-04 increment B, K3 (FSD 1.0 Part B FU-5, FU-16; Annex B §6, §19; YIN-001, YIN-003, YIN-010; TFAI-DEC-R1B-001).

Yearly-Intake runs (tfai_intake_run) over the fiscal periods of increment A: modes, the retrieval window, the date a
document is attributed by, the run summary with its counts and the domains R1 does not deliver; reruns of a reading
are a no-op with the same values and E-FACT-CONFLICT with different ones. Tools intake_run_start, intake_run_status,
intake_run_close. Schema head 18. Reversible while no run exists."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp04_intake_runs.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp04_intake_runs_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0003_wp04_periods")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
