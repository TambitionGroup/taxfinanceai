"""WP-09a backup layer, increment A (FSD 1.0 FU-7, FU-8; TFAI-BDR-S3-001; OPS-009; ISSUE-0027): pgcrypto in schema
tfai_crypto, schema tfai_bk with the single-set staging, the release's table classes, the five SECURITY DEFINER backup
functions owned by tfai_bk_owner, the company and data digests, the catalog fingerprint, the minimal agent registry and
schema head 7. Needs the roles of ops/db/10_backup_roles.sql. Reversible."""
from pathlib import Path

from django.db import migrations

SQL = (Path(__file__).resolve().parent.parent / "sql" / "wp09a_backup.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "wp09a_backup_reverse.sql").read_text(encoding="utf-8")


class Migration(migrations.Migration):
    dependencies = [("operations", "0011_wp00_scope_guard"), ("proposals", "0006_wp01_settings_rendition")]
    operations = [migrations.RunSQL(sql=[SQL], reverse_sql=[REVERSE])]
