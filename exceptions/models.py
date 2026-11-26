"""Exception register (FSD 0.3 §3.2, §4.8, FC-09.01/09.02)."""
import uuid

from django.conf import settings
from django.db import models
from django.db.models.functions import Now

from tenancy.models import Company

RISKS = ("INFO", "LOW", "MEDIUM", "HIGH", "CRITICAL")
OWNER_RISKS = ("HIGH", "CRITICAL")
STATUSES = ("OPEN", "RESOLVED")


class ExceptionRecord(models.Model):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4)
    company = models.ForeignKey(Company, on_delete=models.PROTECT, related_name="+")
    code = models.CharField(max_length=48)
    risk = models.CharField(max_length=8, choices=[(r, r) for r in RISKS])
    subject_type = models.CharField(max_length=24)
    subject_id = models.UUIDField(null=True)
    evidence_refs = models.JSONField(default=dict)
    status = models.CharField(max_length=8, default="OPEN", choices=[(s, s) for s in STATUSES])
    raised_by_kind = models.CharField(max_length=8, choices=[("SYSTEM", "System"), ("USER", "User")])
    raised_by = models.ForeignKey(settings.AUTH_USER_MODEL, null=True, on_delete=models.PROTECT, related_name="+")
    raised_at = models.DateTimeField(db_default=Now())
    assignee = models.ForeignKey(settings.AUTH_USER_MODEL, null=True, on_delete=models.PROTECT, related_name="+")
    next_review_on = models.DateField(null=True)
    resolved_by = models.ForeignKey(settings.AUTH_USER_MODEL, null=True, on_delete=models.PROTECT, related_name="+")
    resolved_at = models.DateTimeField(null=True)
    resolution_reason = models.TextField(default="", blank=True)
    resolution_evidence = models.TextField(default="", blank=True)

    class Meta:
        db_table = "tfai_exception"
        constraints = [
            models.UniqueConstraint(fields=["company", "id"], name="tfai_exception_company_id"),
            models.CheckConstraint(condition=models.Q(risk__in=RISKS), name="tfai_exception_risk"),
            models.CheckConstraint(condition=models.Q(status__in=STATUSES), name="tfai_exception_status"),
            models.CheckConstraint(condition=models.Q(raised_by_kind__in=["SYSTEM", "USER"]), name="tfai_exception_kind"),
            models.CheckConstraint(condition=models.Q(code__regex=r"^[A-Z][A-Z0-9_]{1,47}$"), name="tfai_exception_code"),
        ]
        indexes = [models.Index(fields=["company", "status", "risk"], name="tfai_exc_company_status"),
                   models.Index(fields=["company", "subject_type", "subject_id"], name="tfai_exc_company_subject")]
