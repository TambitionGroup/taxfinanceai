"""B-01 fix DEV-D02: runserver/startup checks read django_migrations as the runtime role."""
from django.db import migrations


class Migration(migrations.Migration):
    dependencies = [("tenancy", "0005_b03_membership_admin")]
    operations = [
        migrations.RunSQL(
            sql=["GRANT SELECT ON public.django_migrations TO tfai_app"],
            reverse_sql=["REVOKE SELECT ON public.django_migrations FROM tfai_app"],
        )
    ]
