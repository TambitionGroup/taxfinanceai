"""Sources (FSD 0.3 §3.2 source_blob, source_record; §4.4). Content columns are insert-only;
state columns are the only runtime-updatable columns (guarded by a transition trigger)."""
import uuid

from django.conf import settings
from django.db import models
from django.db.models.functions import Now

from tenancy.models import Company

IDENTITY = ("UNIQUE", "EXACT_DUPLICATE", "CHANGED")
KINDS = ("DOCUMENT", "STATEMENT_CSV", "LEDGER_SNAPSHOT", "INVOICE_ARTIFACT", "MANUAL_ATTACHMENT")
PROCESSING = ("NEW", "EXTRACTED", "EXTRACTION_FAILED", "PROCESSED", "UNRESOLVED")
EVIDENCE = ("UNREVIEWED", "PARTIALLY_VERIFIED", "VERIFIED", "CONFLICTING", "UNSUPPORTED")


class SourceBlob(models.Model):
    pk = models.CompositePrimaryKey("company_id", "sha256")
    company = models.ForeignKey(Company, on_delete=models.PROTECT, related_name="+")
    sha256 = models.CharField(max_length=64)
    size_bytes = models.BigIntegerField()
    storage_key = models.CharField(max_length=200)
    created_at = models.DateTimeField(db_default=Now())

    class Meta:
        db_table = "tfai_source_blob"
        constraints = [
            models.CheckConstraint(condition=models.Q(sha256__regex=r"^[0-9a-f]{64}$"), name="tfai_source_blob_sha"),
            models.CheckConstraint(condition=models.Q(size_bytes__gte=0), name="tfai_source_blob_size"),
        ]


class SourceRecord(models.Model):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4)
    company = models.ForeignKey(Company, on_delete=models.PROTECT, related_name="+")
    # Composite references (company_id, blob_sha256) and (company_id, related_source_id) are SQL constraints.
    blob_sha256 = models.CharField(max_length=64)
    original_filename = models.CharField(max_length=255)
    media_type = models.CharField(max_length=100)
    uploaded_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.PROTECT, related_name="+")
    uploaded_at = models.DateTimeField(db_default=Now())
    identity_state = models.CharField(max_length=16, choices=[(s, s) for s in IDENTITY])
    related_source_id = models.UUIDField(null=True)
    kind = models.CharField(max_length=20, choices=[(k, k) for k in KINDS])
    processing_state = models.CharField(max_length=20, default="NEW", choices=[(s, s) for s in PROCESSING])
    evidence_state = models.CharField(max_length=20, default="UNREVIEWED", choices=[(s, s) for s in EVIDENCE])
    extracted_text_sha256 = models.CharField(max_length=64, null=True)
    extractor_version = models.CharField(max_length=40, default="", blank=True)
    state_version = models.IntegerField(default=0)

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
