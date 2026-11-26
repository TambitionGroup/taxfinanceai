"""Tenancy data model (B-01 to B-03).

Runtime access rules live in PostgreSQL (RLS policies, grants and SECURITY
DEFINER functions; see migrations and docs/TFAI_F01_F02_Correction_Contract.md).
The runtime role can only SELECT these tables; every write to company,
membership, invitation and entitlement goes through a database function.
"""
import uuid

from django.conf import settings
from django.db import models


class Instance(models.Model):
    """Installation singleton (non-tenant). Written by the Operator CLI only."""

    id = models.SmallIntegerField(primary_key=True, default=1)
    installed_at = models.DateTimeField()
    instance_epoch = models.UUIDField(default=uuid.uuid4)
    mode = models.CharField(max_length=16, default="NORMAL")

    class Meta:
        db_table = "tfai_instance"
        constraints = [
            models.CheckConstraint(condition=models.Q(id=1), name="tfai_instance_singleton"),
            models.CheckConstraint(condition=models.Q(mode__in=["NORMAL", "QUARANTINED"]), name="tfai_instance_mode"),
        ]
