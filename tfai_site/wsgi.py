import os

from django.core.wsgi import get_wsgi_application

os.environ.setdefault("DJANGO_SETTINGS_MODULE", "tfai_site.settings")
application = get_wsgi_application()

# C-03 (FC-10.09): refuse to serve with operator variables or a privileged
# runtime role. Invoked explicitly at application load, not via system checks.
from tenancy.runtime_guard import enforce_runtime_guard  # noqa: E402

enforce_runtime_guard()
