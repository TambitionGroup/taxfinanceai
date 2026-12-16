"""Operator CLI: provision a (synthetic) web account. No self-registration exists.

FSD 1.0 FU-35 (D-04): one user per installation. ``tfai_bootstrap`` creates that user, so this command is frozen: it
refuses whenever an account already exists (E-SECOND-USER), and it never creates a second one."""
from django.contrib.auth import get_user_model
from django.contrib.auth.password_validation import validate_password
from django.core.management.base import BaseCommand, CommandError
from django.db import transaction

from tenancy.operator import (lock_accounts, operator_alias, operator_audit, read_password_file, writer_guard,
                              normalized_email)


class Command(BaseCommand):
    help = "Provision the installation's one web account when none exists (Operator CLI only)."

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
            lock_accounts(alias)
            if User.objects.using(alias).filter(username=email).exists():
                raise CommandError("E-USER-EXISTS")
            if User.objects.using(alias).exists():
                raise CommandError("E-SECOND-USER: this installation already has its one user (FSD 1.0 FU-35).")
            user = User(username=email, email=email)
            validate_password(password, user)
            user.set_password(password)
            user.save(using=alias)
            operator_audit(alias, "USER_PROVISIONED", f"user:{user.pk}")
        self.stdout.write(f"PROVISIONED user_id={user.pk}")
