"""FC-01.01 Operator bootstrap: instance row, the installation's first web user (never staff; FSD 1.0 FU-35) and this
user's right to administer the installation (OD-165, OD-167). Which kind of installation it is follows with
``tfai_installation --edition``; without it the installation is an owner edition."""
from django.contrib.auth import get_user_model
from django.contrib.auth.password_validation import validate_password
from django.core.management.base import BaseCommand, CommandError
from django.db import connections, transaction
from django.utils import timezone

from tenancy.models import Instance
from tenancy.operator import (lock_accounts, operator_alias, operator_audit, read_password_file, writer_guard,
                              normalized_email)


class Command(BaseCommand):
    help = "Bootstrap an empty installation (Operator CLI only)."

    def add_arguments(self, parser):
        parser.add_argument("--email", required=True)
        parser.add_argument("--password-file", required=True)

    def handle(self, *args, **opts):
        alias = operator_alias()
        password = read_password_file(opts["password_file"])
        email = normalized_email(opts["email"])
        User = get_user_model()
        with transaction.atomic(using=alias):
            writer_guard(alias)
            if Instance.objects.using(alias).select_for_update().exists():
                raise CommandError("E-BOOT-EXISTS: installation already bootstrapped.")
            lock_accounts(alias)
            if User.objects.using(alias).exists():
                raise CommandError("E-SECOND-USER: an account already exists (FSD 1.0 FU-35).")
            Instance.objects.using(alias).create(installed_at=timezone.now())
            user = User(username=email, email=email)
            validate_password(password, user)
            user.set_password(password)
            user.save(using=alias)
            operator_audit(alias, "INSTANCE_BOOTSTRAPPED", f"user:{user.pk}")
            with connections[alias].cursor() as cur:
                cur.execute("SELECT tfai_op_administrator_set(%s, 'tfai_bootstrap')", [email])
        self.stdout.write(f"BOOTSTRAPPED first_user_id={user.pk}")
