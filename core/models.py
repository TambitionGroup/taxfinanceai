from django.db import models


class Currency(models.Model):
    """Shipped reference table (R-GLOBAL): runtime SELECT only; changed only by migration."""
    code = models.CharField(max_length=3, primary_key=True)
    exponent = models.PositiveSmallIntegerField()
    name = models.CharField(max_length=64)
    table_version = models.PositiveIntegerField()

    class Meta:
        db_table = "tfai_currency"
        constraints = [
            models.CheckConstraint(condition=models.Q(code__regex=r"^[A-Z]{3}$"), name="tfai_currency_code"),
            models.CheckConstraint(condition=models.Q(exponent__lte=4), name="tfai_currency_exponent"),
        ]
