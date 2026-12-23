"""WP-04 increment D, K3 (FSD 1.0 Part B FU-16, FU-20; Annex B §19, §23; SET-011, LED-003, TAX-003, TAX-025, YIN-004;
TFAI-DEC-R1B-001).

Reference documents of filed years (returns, notices of assessment and reassessment, CPA-final statements) and their
links, carryforwards as references, the trial balance report, the opening baseline (AGREED, DIFFERENCE, UNVERIFIED)
and POST_FINALIZATION_CHANGE. Tools trial_balance_import, reference_register, reference_link_record, reference_list,
opening_baseline_evaluate, opening_baseline_get. Schema head 20. Reversible while none of that history exists."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp04_reference.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp04_reference_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0005_wp04_coverage")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
