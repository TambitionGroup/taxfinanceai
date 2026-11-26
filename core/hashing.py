"""SHA-256 and canonical JSON (FSD 0.3 §3.1: UTF-8, sorted keys, no insignificant whitespace,
integers for amounts, ISO dates)."""
import datetime
import decimal
import hashlib
import json


def sha256_hex(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _default(value):
    if isinstance(value, (datetime.date, datetime.datetime)):
        return value.isoformat()
    if isinstance(value, decimal.Decimal):
        raise TypeError("canonical JSON carries amounts as integer minor units, never float/Decimal")
    raise TypeError(f"not canonical-JSON serialisable: {type(value).__name__}")


def _refuse_float(value):
    """json.dumps serialises float natively (default= is never consulted), so walk the value first."""
    if isinstance(value, float):
        raise TypeError("canonical JSON carries amounts as integer minor units, never float/Decimal")
    if isinstance(value, dict):
        for v in value.values():
            _refuse_float(v)
    elif isinstance(value, (list, tuple)):
        for v in value:
            _refuse_float(v)


def canonical_json(value) -> bytes:
    _refuse_float(value)
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False,
                      default=_default, allow_nan=False).encode("utf-8")


def canonical_sha256(value) -> str:
    return sha256_hex(canonical_json(value))
