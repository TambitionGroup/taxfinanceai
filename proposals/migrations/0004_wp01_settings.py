"""WP-01 company settings (FSD 1.0 FU-4, FU-28, FU-35; SET-004, SET-005, SET-006, SET-008, GATE-006, NFR-017):
settings versions with value provenance, confirmation, impact list and staleness; the R0 settings tools as settings
submissions; settings version 1 for each R0 company. Reversible (tests that rebuild R0 rows undo tenancy 0013 and
everything after it)."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp01_settings.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp01_settings_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("proposals", "0003_wp01_field_rules"), ("api", "0012_wp01_api_call")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
