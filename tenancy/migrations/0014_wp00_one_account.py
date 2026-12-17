"""WP-00 review finding WP00-REV-001: one user per installation, enforced where an account is reactivated
(FSD 1.0 FU-35; SET-001, SET-012). Replaces tfai_op_set_account_active; the reverse restores the 0009 body."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp00_one_account.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp00_one_account_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("tenancy", "0013_wp00_single_user")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
