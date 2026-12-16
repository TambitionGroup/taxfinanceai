"""WP-00 scope guard, database part (FSD 1.0 FU-24 item 3; CORE-016): the canonical DRAFT marker, its byte-exact
check and the registry of T2-related output kinds (empty until R4)."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp00_scope_guard.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("operations", "0010_p1_phase1"), ("tenancy", "0013_wp00_single_user")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)]
