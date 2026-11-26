"""System checks enforcing MVP deployment constraints (B-01)."""
from django.conf import settings
from django.core.checks import Error, register

LOOPBACK_HOSTS = {"127.0.0.1", "localhost", "::1", "[::1]", "testserver"}


@register(deploy=False)
def localhost_only(app_configs, **kwargs):
    """T01-23: MVP binds to loopback only; remote access is a live-use blocker."""
    errors = []
    bad = sorted(set(settings.ALLOWED_HOSTS) - LOOPBACK_HOSTS)
    if bad:
        errors.append(
            Error(
                f"Non-loopback ALLOWED_HOSTS {bad} are not permitted in the MVP.",
                hint="Remote access requires independently verified TLS/access controls (R-MVP-08).",
                id="tfai.E001",
            )
        )
    if "django.contrib.admin" in settings.INSTALLED_APPS:
        errors.append(Error("django.contrib.admin must not be installed (FC-01.09).", id="tfai.E002"))
    return errors
