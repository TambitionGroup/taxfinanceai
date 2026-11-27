"""TaxFinanceAI MVP settings.

All secrets and connection details come from the environment. The runtime web
process connects as ``tfai_app``; Operator CLI commands and migrations use the
separate ``operator`` alias (``tfai_migrator``), which is configured only when
its credentials are present in the environment.
"""
import os
from pathlib import Path

from django.core.exceptions import ImproperlyConfigured

BASE_DIR = Path(__file__).resolve().parent.parent


def _env(name, default=None):
    value = os.environ.get(name, default)
    if value is None:
        raise ImproperlyConfigured(f"Environment variable {name} is required")
    return value


SECRET_KEY = _env("TFAI_SECRET_KEY")
DEBUG = os.environ.get("TFAI_DEBUG", "0") == "1"

# MVP: loopback only. tenancy.checks rejects any other host (T01-23).
ALLOWED_HOSTS = [h.strip() for h in os.environ.get("TFAI_ALLOWED_HOSTS", "127.0.0.1,localhost").split(",") if h.strip()]

# django.contrib.admin is intentionally NOT installed (FC-01.09).
# tenancy precedes staticfiles so its guarded runserver command takes
# precedence (C-03, FC-10.09).
INSTALLED_APPS = [
    "django.contrib.auth",
    "django.contrib.contenttypes",
    "django.contrib.sessions",
    "django.contrib.messages",
    "tenancy",
    "core",
    "exceptions",
    "sources",
    "api",
    "banking",
    "proposals",
    "ledger",
    "workspace",
    "skills",
    "workpapers",
    "delivery",
    "operations",
    "django.contrib.staticfiles",
]

MIDDLEWARE = [
    "django.middleware.security.SecurityMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
    "tenancy.middleware.TenantContextMiddleware",
    "django.contrib.messages.middleware.MessageMiddleware",
    "django.middleware.clickjacking.XFrameOptionsMiddleware",
]

ROOT_URLCONF = "tfai_site.urls"
WSGI_APPLICATION = "tfai_site.wsgi.application"

TEMPLATES = [
    {
        "BACKEND": "django.template.backends.django.DjangoTemplates",
        "DIRS": [],
        "APP_DIRS": True,
        "OPTIONS": {
            "context_processors": [
                "django.template.context_processors.request",
                "django.contrib.auth.context_processors.auth",
                "django.contrib.messages.context_processors.messages",
            ],
        },
    },
]


def _db(user_var, password_var, conn_max_age):
    return {
        "ENGINE": "django.db.backends.postgresql",
        "HOST": _env("TFAI_DB_HOST", "127.0.0.1"),
        "PORT": _env("TFAI_DB_PORT", "5432"),
        "NAME": _env("TFAI_DB_NAME", "tfai"),
        "USER": _env(user_var),
        "PASSWORD": _env(password_var),
        # Persistent connections are deliberate: tenant context is
        # transaction-local, so reuse must never carry context (T01-05).
        "CONN_MAX_AGE": conn_max_age,
    }


DATABASES = {"default": _db("TFAI_DB_USER", "TFAI_DB_PASSWORD", int(os.environ.get("TFAI_CONN_MAX_AGE", "60")))}
if os.environ.get("TFAI_OPERATOR_DB_USER"):
    DATABASES["operator"] = _db("TFAI_OPERATOR_DB_USER", "TFAI_OPERATOR_DB_PASSWORD", 0)

DEFAULT_AUTO_FIELD = "django.db.models.BigAutoField"

AUTH_PASSWORD_VALIDATORS = [
    {"NAME": "django.contrib.auth.password_validation.MinimumLengthValidator", "OPTIONS": {"min_length": 12}},
    {"NAME": "django.contrib.auth.password_validation.CommonPasswordValidator"},
]

LOGIN_URL = "/accounts/login/"
LOGIN_REDIRECT_URL = "/companies/"
LOGOUT_REDIRECT_URL = "/accounts/login/"

SESSION_COOKIE_HTTPONLY = True
SESSION_COOKIE_SAMESITE = "Lax"
CSRF_COOKIE_SAMESITE = "Lax"
X_FRAME_OPTIONS = "DENY"
SECURE_CONTENT_TYPE_NOSNIFF = True

LANGUAGE_CODE = "en-ca"
TIME_ZONE = "America/Toronto"
USE_I18N = False
USE_TZ = True

STATIC_URL = "static/"

LOGGING = {
    "version": 1,
    "disable_existing_loggers": False,
    "handlers": {"console": {"class": "logging.StreamHandler"}},
    "root": {"handlers": ["console"], "level": "WARNING"},
}

# B-04 sources (FSD 0.3 FC-02.01): blob store on a protected volume outside any static or
# media root (nothing serves it but the authorized download view); 20 MiB upload limit.
TFAI_BLOB_ROOT = Path(os.environ.get("TFAI_BLOB_ROOT", BASE_DIR / "var" / "blobs")).resolve()
TFAI_UPLOAD_APPROVED_MAX_BYTES = 20 * 1024 * 1024  # FSD 0.3 FC-02.01; a configuration may lower it, never raise it


def _upload_cap():
    raw = os.environ.get("TFAI_UPLOAD_MAX_BYTES", str(TFAI_UPLOAD_APPROVED_MAX_BYTES))
    try:
        value = int(raw)
    except ValueError:
        raise ImproperlyConfigured("TFAI_UPLOAD_MAX_BYTES must be an integer number of bytes") from None
    if not 1 <= value <= TFAI_UPLOAD_APPROVED_MAX_BYTES:
        raise ImproperlyConfigured(f"TFAI_UPLOAD_MAX_BYTES must be between 1 and {TFAI_UPLOAD_APPROVED_MAX_BYTES} "
                                   "(approved 20 MiB, FC-02.01)")
    return value


TFAI_UPLOAD_MAX_BYTES = _upload_cap()
FILE_UPLOAD_HANDLERS = [
    "sources.uploads.LimitedUploadHandler",  # S02R-03: nothing beyond the cap is spooled
    "django.core.files.uploadhandler.MemoryFileUploadHandler",
    "django.core.files.uploadhandler.TemporaryFileUploadHandler",
]
# S02R-03 extraction budget: complete or EXTRACTION_FAILED, never truncated. The character
# budget admits any UTF-8 text within the upload cap; PDFs are parsed in an isolated worker
# under the memory/decompression and time budgets.
TFAI_EXTRACT_MAX_CHARS = int(os.environ.get("TFAI_EXTRACT_MAX_CHARS", str(TFAI_UPLOAD_APPROVED_MAX_BYTES)))
TFAI_EXTRACT_TIMEOUT_SECONDS = float(os.environ.get("TFAI_EXTRACT_TIMEOUT_SECONDS", "30"))
TFAI_EXTRACT_MAX_MEMORY_MB = int(os.environ.get("TFAI_EXTRACT_MAX_MEMORY_MB", "512"))
