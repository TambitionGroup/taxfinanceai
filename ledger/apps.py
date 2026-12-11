from django.apps import AppConfig


class LedgerConfig(AppConfig):
    """B-07 ledger snapshots, readback and reconcile: SQL tables and tool functions (Architecture H-1)."""
    name = "ledger"
    default_auto_field = "django.db.models.BigAutoField"
