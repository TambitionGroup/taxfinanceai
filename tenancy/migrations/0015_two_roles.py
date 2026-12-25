"""Two kinds of users (Owner order of 2026-12-25, TFAI-DEC-R1C-001): beside the one Owner, a company can have one client.

A client's membership has the role CLIENT and the assurance GMAIL_VERIFIED: Google proved the address that the Owner entered.
"""
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("tenancy", "0014_wp00_one_account")]
    operations = [
        migrations.RemoveConstraint(model_name="membership", name="tfai_membership_role"),
        migrations.AlterField(
            model_name="membership",
            name="role",
            field=models.CharField(choices=[("OWNER", "Owner"), ("CLIENT", "Client")], max_length=8),
        ),
        migrations.AddConstraint(
            model_name="membership",
            constraint=models.CheckConstraint(
                condition=models.Q(role__in=["OWNER", "CLIENT"]), name="tfai_membership_role"
            ),
        ),
        migrations.RemoveConstraint(model_name="membership", name="tfai_membership_assurance"),
        migrations.AlterField(
            model_name="membership",
            name="identity_assurance",
            field=models.CharField(
                choices=[
                    ("COMPANY_CREATOR", "Company creator"),
                    ("INVITE_TOKEN_ONLY", "Invite token only"),
                    ("GMAIL_VERIFIED", "Gmail verified by Google"),
                ],
                max_length=24,
            ),
        ),
        migrations.AddConstraint(
            model_name="membership",
            constraint=models.CheckConstraint(
                condition=models.Q(identity_assurance__in=["COMPANY_CREATOR", "INVITE_TOKEN_ONLY", "GMAIL_VERIFIED"]),
                name="tfai_membership_assurance",
            ),
        ),
    ]
