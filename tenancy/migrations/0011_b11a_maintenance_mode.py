"""B-11A: instance mode MAINTENANCE (FSD 0.3 §4.10, FC-10.10)."""
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("tenancy", "0010_c01_membership_identity")]
    operations = [
        migrations.RemoveConstraint(model_name="instance", name="tfai_instance_mode"),
        migrations.AddConstraint(
            model_name="instance",
            constraint=models.CheckConstraint(condition=models.Q(mode__in=["NORMAL", "MAINTENANCE", "QUARANTINED"]),
                                              name="tfai_instance_mode"),
        ),
    ]
