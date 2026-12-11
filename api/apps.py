from django.apps import AppConfig


class ApiConfig(AppConfig):
    """Architecture H-1: the database call contract used by the MCP Worker (tfai_api_call)."""
    name = "api"
    default_auto_field = "django.db.models.BigAutoField"
