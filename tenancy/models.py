"""Tenancy data model (B-01 to B-03).

Runtime access rules live in PostgreSQL (RLS policies, grants and SECURITY
DEFINER functions; see migrations and docs/TFAI_F01_F02_Correction_Contract.md).
The runtime role can only SELECT these tables; every write to company,
membership, invitation and entitlement goes through a database function.
"""
import uuid

from django.conf import settings
from django.db import models
from django.db.models import functions  # noqa: F401  (models.functions.Now)


class Instance(models.Model):
    """Installation singleton (non-tenant). Written by the Operator CLI only."""

    id = models.SmallIntegerField(primary_key=True, default=1)
    installed_at = models.DateTimeField()
    instance_epoch = models.UUIDField(default=uuid.uuid4)
    mode = models.CharField(max_length=24, default="NORMAL")
    backup_id = models.UUIDField(null=True)          # B-19: the backup this instance was restored from
    restored_at = models.DateTimeField(null=True)    # B-19: set by the restore command before the app starts

    class Meta:
        db_table = "tfai_instance"
        constraints = [
            models.CheckConstraint(condition=models.Q(id=1), name="tfai_instance_singleton"),
            models.CheckConstraint(condition=models.Q(mode__in=["NORMAL", "MAINTENANCE", "RESTORED_QUARANTINE"]),
                                   name="tfai_instance_mode"),
        ]


# The relation of a person to one company (Owner decision of 2026-12-26, TFAI-DEC-NEXT-002): its owner, a CPA (added to an own
# company, or the CPA who keeps it), or the client of the CPA, who sees that company only. The platform operator is no member of a
# company by that right (tfai_administrator). The former role USER remains only in history (invitation rows and audit events).
ROLE_CHOICES = [("OWNER", "Owner"), ("CPA", "CPA"), ("CLIENT", "Client")]
ASSURANCES = [
    ("COMPANY_CREATOR", "Company creator"),
    ("INVITE_TOKEN_ONLY", "Invite token only"),
    ("GMAIL_VERIFIED", "Gmail verified by Google"),
]
HISTORY_ROLE_CHOICES = [("OWNER", "Owner"), ("USER", "User"), ("CPA", "CPA")]  # invitation rows (read-only history)
ROLES = tuple(code for code, _ in ROLE_CHOICES)
WORKSPACE_STATES = [("OWNER_PENDING", "Owner pending"), ("ACTIVE", "Active")]


class Company(models.Model):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4)
    legal_name = models.CharField(max_length=200)
    workspace_state = models.CharField(max_length=16, choices=WORKSPACE_STATES)
    created_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.PROTECT, related_name="+")
    created_at = models.DateTimeField(db_default=models.functions.Now())
    profile_version_current = models.IntegerField(db_default=0)

    class Meta:
        db_table = "tfai_company"
        constraints = [
            models.CheckConstraint(
                condition=models.Q(workspace_state__in=["OWNER_PENDING", "ACTIVE"]), name="tfai_company_state"
            ),
            models.CheckConstraint(condition=~models.Q(legal_name=""), name="tfai_company_name_nonempty"),
        ]


class Membership(models.Model):
    company = models.ForeignKey(Company, on_delete=models.PROTECT, related_name="memberships")
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.PROTECT, related_name="+")
    role = models.CharField(max_length=8, choices=ROLE_CHOICES)
    status = models.CharField(max_length=8, choices=[("ACTIVE", "Active"), ("REVOKED", "Revoked")])
    identity_assurance = models.CharField(max_length=24, choices=ASSURANCES)
    granted_by = models.ForeignKey(settings.AUTH_USER_MODEL, null=True, on_delete=models.PROTECT, related_name="+")
    created_at = models.DateTimeField(db_default=models.functions.Now())
    revoked_by = models.ForeignKey(settings.AUTH_USER_MODEL, null=True, on_delete=models.PROTECT, related_name="+")
    revoked_at = models.DateTimeField(null=True)

    class Meta:
        db_table = "tfai_membership"
        constraints = [
            models.CheckConstraint(condition=models.Q(role__in=["OWNER", "CPA", "CLIENT"]), name="tfai_membership_role"),
            models.CheckConstraint(condition=models.Q(status__in=["ACTIVE", "REVOKED"]), name="tfai_membership_status"),
            models.CheckConstraint(
                condition=models.Q(identity_assurance__in=["COMPANY_CREATOR", "INVITE_TOKEN_ONLY", "GMAIL_VERIFIED"]),
                name="tfai_membership_assurance",
            ),
            models.UniqueConstraint(
                fields=["company", "user"], condition=models.Q(status="ACTIVE"), name="tfai_membership_one_active"
            ),
        ]
        indexes = [models.Index(fields=["user", "status"], name="tfai_membership_user_idx")]


class AuditEvent(models.Model):
    """Append-only operational audit (runtime INSERT only; UPDATE/DELETE/TRUNCATE rejected by trigger)."""

    company = models.ForeignKey(Company, null=True, on_delete=models.PROTECT, related_name="+")
    actor_user_id = models.BigIntegerField(null=True)
    actor_kind = models.CharField(max_length=8, choices=[("USER", "User"), ("OPERATOR", "Operator"), ("SYSTEM", "System")])
    action = models.CharField(max_length=64)
    subject_ref = models.CharField(max_length=200)
    detail = models.JSONField(db_default=models.Value({}, output_field=models.JSONField()))
    at = models.DateTimeField(db_default=models.functions.Now())

    class Meta:
        db_table = "tfai_audit_event"
        constraints = [
            models.CheckConstraint(
                condition=models.Q(actor_kind__in=["USER", "OPERATOR", "SYSTEM"]), name="tfai_audit_actor_kind"
            )
        ]
        indexes = [models.Index(fields=["company", "at"], name="tfai_audit_company_idx")]


class Invitation(models.Model):
    """One-use invitation. Only the SHA-256 of the token is stored; runtime has
    no SELECT on ``token_sha256`` and no write access at all (functions only)."""

    id = models.UUIDField(primary_key=True, default=uuid.uuid4)
    company = models.ForeignKey(Company, on_delete=models.PROTECT, related_name="+")
    kind = models.CharField(max_length=12, choices=[("FIRST_OWNER", "First Owner"), ("MEMBER", "Member")])
    token_sha256 = models.CharField(max_length=64, unique=True)
    intended_email = models.CharField(max_length=254)
    role = models.CharField(max_length=8, choices=HISTORY_ROLE_CHOICES)
    expires_at = models.DateTimeField()
    consumed_at = models.DateTimeField(null=True)
    consumed_by = models.ForeignKey(settings.AUTH_USER_MODEL, null=True, on_delete=models.PROTECT, related_name="+")
    created_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.PROTECT, related_name="+")
    created_at = models.DateTimeField(db_default=models.functions.Now())

    class Meta:
        db_table = "tfai_invitation"
        constraints = [
            models.CheckConstraint(condition=models.Q(role__in=["OWNER", "USER", "CPA"]), name="tfai_invitation_role"),
            models.CheckConstraint(condition=models.Q(kind__in=["FIRST_OWNER", "MEMBER"]), name="tfai_invitation_kind"),
            models.CheckConstraint(
                condition=~models.Q(kind="FIRST_OWNER") | models.Q(role="OWNER"), name="tfai_invitation_first_owner_role"
            ),
            models.CheckConstraint(condition=models.Q(token_sha256__regex=r"^[0-9a-f]{64}$"), name="tfai_invitation_hash"),
        ]


class Entitlement(models.Model):
    """The right of an account to open companies (F-02; TFAI-DEC-NEXT-002). Not a tenant role; it gives access to no company.
    The Operator CLI gives it, or the platform operator when a CPA is admitted; it ends by valid_until, the row stays."""

    KINDS = [("COMPANY_CREATE", "Create own company as Owner"), ("CPA_CLIENT_CREATE", "Create OWNER_PENDING client")]
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.PROTECT, related_name="+")
    kind = models.CharField(max_length=20, choices=KINDS)
    granted_at = models.DateTimeField(db_default=models.functions.Now())
    granted_by = models.ForeignKey(settings.AUTH_USER_MODEL, null=True, on_delete=models.PROTECT, related_name="+")
    valid_until = models.DateTimeField(null=True)

    class Meta:
        db_table = "tfai_entitlement"
        constraints = [
            models.UniqueConstraint(
                fields=["user", "kind"], condition=models.Q(valid_until__isnull=True), name="tfai_entitlement_one_open"
            ),
            models.CheckConstraint(
                condition=models.Q(kind__in=["COMPANY_CREATE", "CPA_CLIENT_CREATE"]), name="tfai_entitlement_kind"
            ),
        ]
