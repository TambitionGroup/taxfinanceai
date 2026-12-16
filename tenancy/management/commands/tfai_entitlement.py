"""Operator CLI: grant or revoke an installation-level creation entitlement (F-02).
Entitlements are not tenant roles and give no access to any company.

FSD 1.0 FU-35 (D-04): CPA_CLIENT_CREATE is retired with client-company creation. It can still be revoked (an R0 row),
never granted (E-ENTITLEMENT-RETIRED); COMPANY_CREATE stays the bootstrap guard of company_create."""
import json

from django.contrib.auth import get_user_model
from django.core.management.base import BaseCommand, CommandError
from django.db import transaction

from tenancy.models import Entitlement
from tenancy.operator import operator_alias, operator_audit, writer_guard, normalized_email

KINDS = [k for k, _ in Entitlement.KINDS]
RETIRED = {"CPA_CLIENT_CREATE"}


class Command(BaseCommand):
    help = "Grant or revoke a creation entitlement (Operator CLI only)."

    def add_arguments(self, parser):
        parser.add_argument("--email", required=True)
        group = parser.add_mutually_exclusive_group(required=True)
        group.add_argument("--grant", choices=KINDS)
        group.add_argument("--revoke", choices=KINDS)

    def handle(self, *args, **opts):
        alias = operator_alias()
        email = normalized_email(opts["email"])
        try:
            user = get_user_model().objects.using(alias).get(username=email)
        except get_user_model().DoesNotExist:
            raise CommandError("E-USER-NOT-FOUND") from None
        kind = opts["grant"] or opts["revoke"]
        if opts["grant"] in RETIRED:
            raise CommandError("E-ENTITLEMENT-RETIRED")
        with transaction.atomic(using=alias):
            writer_guard(alias)
            if opts["grant"]:
                Entitlement.objects.using(alias).get_or_create(user=user, kind=kind)
                action = "ENTITLEMENT_GRANTED"
            else:
                Entitlement.objects.using(alias).filter(user=user, kind=kind).delete()
                action = "ENTITLEMENT_REVOKED"
            operator_audit(alias, action, f"user:{user.pk}", json.dumps({"kind": kind}))
        self.stdout.write(f"{action} user_id={user.pk} kind={kind}")
