"""Sources (FSD 0.3 §3.2 source_record; §4.4; H-2 rev 6 §3). The original lives in the Owner's Google Drive
(H-2): a record starts as a PENDING candidate (a claim) and only the Owner-run verifier sets it VERIFIED or
REJECTED, with the proven SHA-256 and size. Content columns are otherwise insert-only; state columns are the
only runtime-updatable columns (guarded by a transition trigger)."""
import uuid

from django.conf import settings
from django.db import models
from django.db.models.functions import Now

from tenancy.models import Company

IDENTITY = ("UNIQUE", "EXACT_DUPLICATE", "CHANGED")
KINDS = ("DOCUMENT", "STATEMENT_CSV", "LEDGER_SNAPSHOT", "INVOICE_ARTIFACT", "MANUAL_ATTACHMENT")
PROCESSING = ("NEW", "EXTRACTED", "EXTRACTION_FAILED", "PROCESSED", "UNRESOLVED")
INTEGRITY = ("PENDING", "VERIFIED", "REJECTED")
EVIDENCE = ("UNREVIEWED", "PARTIALLY_VERIFIED", "VERIFIED", "CONFLICTING", "UNSUPPORTED")


class SourceRecord(models.Model):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4)
    company = models.ForeignKey(Company, on_delete=models.PROTECT, related_name="+")
    # Composite reference (company_id, related_source_id) is an SQL constraint. blob_sha256 is the design's
    # `sha256` (H-2 §3): NULL while PENDING, set once by the verifier commit.
    blob_sha256 = models.CharField(max_length=64, null=True)
    original_filename = models.CharField(max_length=255)
    media_type = models.CharField(max_length=100)
    uploaded_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.PROTECT, related_name="+")
    uploaded_at = models.DateTimeField(db_default=Now())
    identity_state = models.CharField(max_length=16, null=True, choices=[(s, s) for s in IDENTITY])
    related_source_id = models.UUIDField(null=True)
    kind = models.CharField(max_length=20, choices=[(k, k) for k in KINDS])
    processing_state = models.CharField(max_length=20, default="NEW", choices=[(s, s) for s in PROCESSING])
    evidence_state = models.CharField(max_length=20, default="UNREVIEWED", choices=[(s, s) for s in EVIDENCE])
    extracted_text_sha256 = models.CharField(max_length=64, null=True)
    extractor_version = models.CharField(max_length=40, default="", blank=True)
    state_version = models.IntegerField(default=0)
    integrity_state = models.CharField(max_length=10, default="PENDING", choices=[(s, s) for s in INTEGRITY])
    integrity_reason = models.TextField(default="", blank=True)
    size_bytes = models.BigIntegerField(null=True)
    batch_id = models.UUIDField(null=True)
    inbox_file_id = models.TextField(null=True)
    copy_file_id = models.TextField(null=True)
    verified_at = models.DateTimeField(null=True)
    decided_receipt_id = models.UUIDField(null=True)

    class Meta:
        db_table = "tfai_source_record"
        constraints = [
            models.UniqueConstraint(fields=["company", "id"], name="tfai_source_record_company_id"),
            models.CheckConstraint(condition=models.Q(identity_state__in=IDENTITY), name="tfai_source_identity"),
            models.CheckConstraint(condition=models.Q(kind__in=KINDS), name="tfai_source_kind"),
            models.CheckConstraint(condition=models.Q(processing_state__in=PROCESSING), name="tfai_source_processing"),
            models.CheckConstraint(condition=models.Q(evidence_state__in=EVIDENCE), name="tfai_source_evidence"),
            models.CheckConstraint(condition=models.Q(identity_state="UNIQUE", related_source_id__isnull=True)
                                   | (~models.Q(identity_state="UNIQUE") & models.Q(related_source_id__isnull=False)),
                                   name="tfai_source_identity_link"),
            models.CheckConstraint(condition=models.Q(state_version__gte=0), name="tfai_source_state_version"),
        ]
        indexes = [models.Index(fields=["company", "blob_sha256"], name="tfai_src_company_sha"),
                   models.Index(fields=["company", "original_filename"], name="tfai_src_company_name")]
