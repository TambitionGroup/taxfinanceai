"""B-19: instance mode RESTORED_QUARANTINE (replaces the unused QUARANTINED) and restore identity
(FSD 0.3 §4.10, FC-10.03)."""
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("tenancy", "0011_b11a_maintenance_mode")]
    operations = [
        migrations.RemoveConstraint(model_name="instance", name="tfai_instance_mode"),
        migrations.AlterField(model_name="instance", name="mode", field=models.CharField(default="NORMAL", max_length=24)),
        migrations.AddField(model_name="instance", name="backup_id", field=models.UUIDField(null=True)),
        migrations.AddField(model_name="instance", name="restored_at", field=models.DateTimeField(null=True)),
        migrations.AddConstraint(
            model_name="instance",
            constraint=models.CheckConstraint(condition=models.Q(mode__in=["NORMAL", "MAINTENANCE", "RESTORED_QUARANTINE"]),
                                              name="tfai_instance_mode"),
        ),
    ]
