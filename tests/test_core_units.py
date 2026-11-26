"""core: minor-unit money and canonical hashing (FSD 0.3 §3.1). Pure functions plus the shipped
currency table, which must agree with CURRENCY_EXPONENTS."""
import datetime
import decimal

import pytest

from core import hashing, money
from tenancy.errors import DomainError

from .conftest import super_sql


def code(fn, *args):
    with pytest.raises(DomainError) as e:
        fn(*args)
    return e.value.code


@pytest.mark.parametrize("text,cur,minor", [("12.5", "CAD", 1250), ("12.50", "CAD", 1250), ("0", "USD", 0),
                                            ("-4.75", "EUR", -475), ("+3", "GBP", 300), ("1500", "JPY", 1500),
                                            (" 7.01 ", "CAD", 701)])
def test_parse_minor_accepts_plain_decimals(text, cur, minor):
    assert money.parse_minor(text, cur) == minor


def test_parse_minor_refusals():
    assert code(money.parse_minor, "1,234.50", "CAD") == "E-INPUT-AMOUNT"
    assert code(money.parse_minor, "1e3", "CAD") == "E-INPUT-AMOUNT"
    assert code(money.parse_minor, "", "CAD") == "E-INPUT-AMOUNT"
    assert code(money.parse_minor, "1.005", "CAD") == "E-AMT-PRECISION"
    assert code(money.parse_minor, "1.5", "JPY") == "E-AMT-PRECISION"
    assert code(money.parse_minor, "1.00", "XYZ") == "E-CURRENCY"
    assert code(money.parse_minor, "99999999999999.99", "CAD") == "E-AMT-RANGE"


def test_add_and_format_minor():
    assert money.add_minor("CAD", 1050, "CAD", -50) == 1000
    assert code(money.add_minor, "CAD", 1, "USD", 1) == "E-CURRENCY-MIX"
    assert code(money.check_range, 1.5) == "E-AMT-RANGE"
    assert code(money.check_range, True) == "E-AMT-RANGE"
    assert money.format_minor(-1205, "CAD") == "-12.05" and money.format_minor(7, "USD") == "0.07"
    assert money.format_minor(1500, "JPY") == "1500"


def test_currency_table_matches_exponents(bootstrapped):
    assert dict(super_sql("SELECT code, exponent FROM tfai_currency ORDER BY 1")) == money.CURRENCY_EXPONENTS


def test_canonical_json_is_sorted_compact_utf8_and_hash_is_stable():
    v = {"b": 1, "a": {"z": "é", "y": datetime.date(2026, 1, 5)}}
    assert hashing.canonical_json(v) == '{"a":{"y":"2026-01-05","z":"é"},"b":1}'.encode()
    assert hashing.canonical_sha256(v) == hashing.canonical_sha256({"a": {"y": datetime.date(2026, 1, 5), "z": "é"},
                                                                    "b": 1})
    assert hashing.sha256_hex(b"") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"


@pytest.mark.parametrize("bad", [1.5, decimal.Decimal("1.50"), {"amount": 0.1}, [float("nan")]])
def test_canonical_json_refuses_float_and_decimal_amounts(bad):
    with pytest.raises((TypeError, ValueError)):
        hashing.canonical_json(bad)
