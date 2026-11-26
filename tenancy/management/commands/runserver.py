"""runserver with the C-03 runtime guard (FC-10.09).

Extends the staticfiles runserver (static file serving unchanged). The guard
runs before the server binds, independent of Django's automatic checks.
"""
from django.contrib.staticfiles.management.commands.runserver import Command as StaticRunserver
from django.core.exceptions import ImproperlyConfigured
from django.core.management.base import CommandError

from tenancy.runtime_guard import enforce_runtime_guard


class Command(StaticRunserver):
    def handle(self, *args, **options):
        try:
            enforce_runtime_guard()
        except ImproperlyConfigured as exc:
            raise CommandError(str(exc)) from exc
        return super().handle(*args, **options)
