"""tfai.E005: the blob store must lie outside every web-served root (FC-02.01, T02-11)."""
from pathlib import Path

from django.conf import settings
from django.core.checks import Error, register


def _web_roots():
    roots = [getattr(settings, "STATIC_ROOT", None), getattr(settings, "MEDIA_ROOT", None)]
    roots += list(getattr(settings, "STATICFILES_DIRS", []))
    from django.apps import apps
    roots += [Path(a.path) / "static" for a in apps.get_app_configs()]
    return [Path(r).resolve() for r in roots if r]


@register()
def blob_root_outside_web_roots(app_configs, **kwargs):
    blob = Path(settings.TFAI_BLOB_ROOT).resolve()
    bad = [str(r) for r in _web_roots() if blob == r or r in blob.parents]
    if bad:
        return [Error(f"TFAI_BLOB_ROOT {blob} lies inside a web-served root {bad}.", id="tfai.E005")]
    return []
