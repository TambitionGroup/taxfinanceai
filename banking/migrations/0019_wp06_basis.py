"""WP-06 increment F, K3 (FSD 1.0 Part B §21 FU-18; LED-006, NFR-021; TFAI-DEC-R1B-001).

Every output that shows a ledger figure carries the ledger basis of its export (snapshot or report id, as-of, age in
days, coverage): the reconciliation report and run, the opening baseline rows, the ledger compare, the ledger report
as the tools show it, the correction request history, the R0 snapshot and the R0 readback results. An output whose
basis lacks one of them is refused with E-TRACE-MISSING. Schema head 33. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp06_basis.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp06_basis_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("banking", "0018_wp06_cpa")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
