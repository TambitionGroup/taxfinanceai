"""H-2 I-1 (DEV-06G): original custody data model; the content store (tfai_source_blob, R2) is removed.
The database change is the SQL file; the state operations keep Django's model state in step with it."""
from pathlib import Path

from django.db import migrations, models

SQL = (Path(__file__).resolve().parent.parent / "sql" / "h2_i1_custody.sql").read_text(encoding="utf-8")
INTEGRITY = [(s, s) for s in ("PENDING", "VERIFIED", "REJECTED")]
IDENTITY = [(s, s) for s in ("UNIQUE", "EXACT_DUPLICATE", "CHANGED")]


class Migration(migrations.Migration):
    dependencies = [("sources", "0004_h1_tools"), ("skills", "0004_manual_provider"), ("operations", "0003_rev012")]
    operations = [
        migrations.SeparateDatabaseAndState(
            database_operations=[migrations.RunSQL(sql=[SQL], reverse_sql=migrations.RunSQL.noop)],
            state_operations=[
                migrations.DeleteModel(name="SourceBlob"),
                migrations.AlterField("sourcerecord", "blob_sha256", models.CharField(max_length=64, null=True)),
                migrations.AlterField("sourcerecord", "identity_state",
                                      models.CharField(max_length=16, null=True, choices=IDENTITY)),
                migrations.AddField("sourcerecord", "integrity_state",
                                    models.CharField(max_length=10, default="PENDING", choices=INTEGRITY)),
                migrations.AddField("sourcerecord", "integrity_reason", models.TextField(default="", blank=True)),
                migrations.AddField("sourcerecord", "size_bytes", models.BigIntegerField(null=True)),
                migrations.AddField("sourcerecord", "batch_id", models.UUIDField(null=True)),
                migrations.AddField("sourcerecord", "inbox_file_id", models.TextField(null=True)),
                migrations.AddField("sourcerecord", "copy_file_id", models.TextField(null=True)),
                migrations.AddField("sourcerecord", "verified_at", models.DateTimeField(null=True)),
                migrations.AddField("sourcerecord", "decided_receipt_id", models.UUIDField(null=True)),
            ],
        ),
    ]
