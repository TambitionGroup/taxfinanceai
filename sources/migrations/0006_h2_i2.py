"""H-2 I-2 (DEV-06G): database side of the verifier, sweep, recovery and root registration CLI; consumer
predicates (§5); restore release (§10); worklist (H2R4-N02); Owner amendment A-1 (verifier actor OWNER or CPA)."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "h2_i2_custody.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("sources", "0005_h2_custody"), ("workspace", "0001_workspace"), ("delivery", "0001_delivery")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
