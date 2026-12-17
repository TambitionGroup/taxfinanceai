"""WP-01 field rules, K3 part (FSD 1.0 FU-27; UI-017; GATE-006): the rule file (generated SQL of
proposals/rules/tfai_field_rules.json, see tools/field_rules.py), the check functions and declared tool parameters.
Reversible (tests that rebuild R0 rows undo tenancy 0013 and everything after it)."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp01_field_rules.sql").read_text(encoding="utf-8")
DATA = (Path(__file__).resolve().parent.parent / "sql" / "wp01_field_rules_data.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp01_field_rules_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("proposals", "0002_settings"), ("operations", "0011_wp00_scope_guard")]
    operations = [migrations.RunSQL(sql=[SQL, DATA], reverse_sql=[REVERSE])]
