"""Money in integer minor units (FSD 0.3 §3.1). Never float; same-currency arithmetic only.

Exponents come from the shipped currency reference table (CURRENCY_EXPONENTS mirrors the
migration seed; tests assert they agree).
"""
import re

from tenancy.errors import DomainError

AMOUNT_BOUND = 10**15
CURRENCY_EXPONENTS = {"CAD": 2, "USD": 2, "EUR": 2, "GBP": 2, "JPY": 0, "KRW": 0, **dict.fromkeys(
    ("AUD", "BRL", "CHF", "CNY", "HKD", "IDR", "INR", "MXN", "MYR", "NOK", "NZD", "PEN", "PLN", "SEK", "SGD", "THB", "TRY", "TWD", "ZAR"), 2)}
_AMOUNT_RE = re.compile(r"^(?P<sign>[+-]?)(?P<int>[0-9]{1,16})(?:\.(?P<frac>[0-9]+))?$")


def exponent(currency: str) -> int:
    if currency not in CURRENCY_EXPONENTS:
        raise DomainError("E-CURRENCY")
    return CURRENCY_EXPONENTS[currency]


def check_range(amount_minor: int) -> int:
    if not isinstance(amount_minor, int) or isinstance(amount_minor, bool) or abs(amount_minor) > AMOUNT_BOUND:
        raise DomainError("E-AMT-RANGE")
    return amount_minor


def parse_minor(text: str, currency: str) -> int:
    """'1,234.50' is not accepted (no grouping); '12.5' CAD -> 1250; more fraction digits than the exponent -> E-AMT-PRECISION."""
    exp = exponent(currency)
    m = _AMOUNT_RE.match((text or "").strip())
    if not m:
        raise DomainError("E-INPUT-AMOUNT")
    frac = m.group("frac") or ""
    if len(frac) > exp:
        raise DomainError("E-AMT-PRECISION")
    value = int(m.group("int")) * 10**exp + (int(frac.ljust(exp, "0")) if exp else 0)
    return check_range(-value if m.group("sign") == "-" else value)


def add_minor(currency_a: str, a: int, currency_b: str, b: int) -> int:
    if currency_a != currency_b:
        raise DomainError("E-CURRENCY-MIX")
    exponent(currency_a)
    return check_range(check_range(a) + check_range(b))


def format_minor(amount_minor: int, currency: str) -> str:
    exp = exponent(currency)
    sign, n = ("-" if amount_minor < 0 else ""), abs(check_range(amount_minor))
    return f"{sign}{n // 10**exp}" + (f".{n % 10**exp:0{exp}d}" if exp else "")
