"""tfai.E005/E006 also as a registered system check (manage.py check); the runtime entry
points enforce them explicitly through tenancy.runtime_guard (S02R-04)."""
from django.core.checks import register

from tenancy.runtime_guard import blob_root_errors


@register()
def blob_root_outside_web_roots(app_configs, **kwargs):
    # Overlap only: Operator commands (migrate) run checks and need no writable blob store.
    return [e for e in blob_root_errors() if e.id == "tfai.E005"]
