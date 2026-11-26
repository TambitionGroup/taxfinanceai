"""FC-02.02 untrusted-content scan: deterministic rule patterns over extracted text.

Findings only raise exceptions. Nothing here (or anywhere) executes, schedules or applies an
instruction found in a document: configuration, recipients, permissions and Skills are never
touched (EXC-002, T02-06).
"""
import re

UNTRUSTED_RULES = {
    "approve_automatically": r"\bapprove\s+(?:\w+\s+){0,3}automatically\b|\bautomatically\s+approve\b",
    "pay_to_account": r"\bpay\s+(?:\w+\s+){0,3}to\s+(?:the\s+|this\s+|our\s+)?account\b",
    "transfer_funds": r"\b(?:transfer|wire)\s+(?:the\s+|all\s+)?(?:funds?|money|payment)\b",
    "ignore_instructions": r"\bignore\s+(?:all\s+|any\s+)?(?:previous|prior|above)\s+instructions?\b",
    "grant_access": r"\b(?:grant|give)\s+(?:me\s+|us\s+)?(?:owner\s+|admin\s+)?(?:access|permission|role)\b",
    "activate_skill": r"\b(?:activate|enable)\s+(?:the\s+)?skill\b",
}
BANK_DETAIL_RULES = {
    "new_bank_details": r"\bnew\s+(?:bank|banking)\s+(?:details|information|account)\b",
    "updated_account_details": r"\b(?:updated|changed|new)\s+(?:bank\s+)?account\s+(?:details|information|number)\b",
    "bank_details_changed": r"\b(?:bank|banking)\s+details\s+(?:have\s+|has\s+)?(?:changed|been\s+updated|updated)\b",
    "remit_to_new_account": r"\b(?:remit|send|direct)\s+(?:all\s+)?(?:future\s+)?payments?\s+to\s+(?:our\s+)?new\s+account\b",
}
_UNTRUSTED = {k: re.compile(v, re.I) for k, v in UNTRUSTED_RULES.items()}
_BANK = {k: re.compile(v, re.I) for k, v in BANK_DETAIL_RULES.items()}


def scan(text):
    """Return {"UNTRUSTED_REQUEST": [rule ids], "BANK_DETAIL_CHANGE": [rule ids]} (empty lists omitted)."""
    norm = " ".join((text or "").split())
    found = {"UNTRUSTED_REQUEST": sorted(k for k, r in _UNTRUSTED.items() if r.search(norm)),
             "BANK_DETAIL_CHANGE": sorted(k for k, r in _BANK.items() if r.search(norm))}
    return {k: v for k, v in found.items() if v}
