"""WP-00 OR-13 cleanup: one user, one role (FSD 1.0 FU-35, D-04; SET-002).

Runs after every other app's latest migration: it removes tools those migrations added to the catalogue. The SQL
converts the data (fail-closed when a second person holds an ACTIVE membership or account); the constraint is then
replaced so that a membership with any role other than OWNER is refused.
"""
from pathlib import Path

from django.db import migrations, models

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp00_single_user.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [
        ("tenancy", "0012_b19_restore_state"),
        ("api", "0011_r27_mcp_entry"),
        ("banking", "0002_coverage"),
        ("core", "0002_currency_seed"),
        ("delivery", "0001_delivery"),
        ("exceptions", "0004_h1_tools"),
        ("ledger", "0001_ledger"),
        ("operations", "0010_p1_phase1"),
        ("proposals", "0002_settings"),
        ("skills", "0005_r14_manual_result"),
        ("sources", "0006_h2_i2"),
        ("workpapers", "0002_checklist"),
        ("workspace", "0001_workspace"),
    ]
    operations = [
        migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop),
        migrations.RemoveConstraint(model_name="membership", name="tfai_membership_role"),
        migrations.AlterField(
            model_name="membership", name="role", field=models.CharField(choices=[("OWNER", "Owner")], max_length=8)
        ),
        migrations.AddConstraint(
            model_name="membership",
            constraint=models.CheckConstraint(condition=models.Q(role="OWNER"), name="tfai_membership_role"),
        ),
    ]
