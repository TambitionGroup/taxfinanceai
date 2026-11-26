from django.apps import AppConfig


class SkillsConfig(AppConfig):
    """B-10 Skill v1: templates, versions, activation, provider policy, tasks and guarded runs (SQL),
    and the MockA/MockB adapters (FSD 0.3 §7.5)."""
    name = "skills"
    default_auto_field = "django.db.models.BigAutoField"
