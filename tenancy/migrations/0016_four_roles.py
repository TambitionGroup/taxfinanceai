"""Four roles (Owner decisions OD-120, OD-165 to OD-167, TFAI-DEC-NEXT-002): a company can have a CPA beside its owner.

A membership may have the role CPA, and the right to open companies gets an end and the person who gave it instead of vanishing
when it is withdrawn. On the way back the ended rights go first, because the former constraint allows one row per person and kind.
"""
from django.conf import settings
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("tenancy", "0015_two_roles")]
    operations = [
        migrations.RemoveConstraint(model_name="membership", name="tfai_membership_role"),
        migrations.AlterField(
            model_name="membership",
            name="role",
            field=models.CharField(choices=[("OWNER", "Owner"), ("CPA", "CPA"), ("CLIENT", "Client")], max_length=8),
        ),
        migrations.AddConstraint(
            model_name="membership",
            constraint=models.CheckConstraint(
                condition=models.Q(role__in=["OWNER", "CPA", "CLIENT"]), name="tfai_membership_role"
            ),
        ),
        migrations.RemoveConstraint(model_name="entitlement", name="tfai_entitlement_unique"),
        migrations.AddField(
            model_name="entitlement",
            name="granted_by",
            field=models.ForeignKey(
                null=True, on_delete=models.PROTECT, related_name="+", to=settings.AUTH_USER_MODEL
            ),
        ),
        migrations.AddField(model_name="entitlement", name="valid_until", field=models.DateTimeField(null=True)),
        migrations.AddConstraint(
            model_name="entitlement",
            constraint=models.UniqueConstraint(
                condition=models.Q(valid_until__isnull=True), fields=("user", "kind"), name="tfai_entitlement_one_open"
            ),
        ),
        migrations.RunSQL(
            sql=migrations.RunSQL.noop,
            reverse_sql="DELETE FROM public.tfai_entitlement WHERE valid_until IS NOT NULL",
        ),
    ]
