"""AI adapter interface (FSD 0.3 §7.5): invoke(request) -> response | ProviderError.

Adapters run outside any database transaction, receive only the request the database assembled
(current company, permitted categories, masked identifiers, opaque per-run refs), keep no state
across runs or companies, have no tools and no database access. MOCK_A and MOCK_B are
deterministic; OPENAI and CLAUDE refuse before any network I/O while paid use is disabled (D-05).
This module imports no network library."""
import copy

KEYWORDS = (("OFFICE", "6200 Office"), ("TRAVEL", "6300 Travel"), ("SOFTWARE", "6400 Software"))
DEFAULT_ACCOUNT = "6900 Uncategorized"
OFFSET_ACCOUNT = "1000 Bank"


class ProviderError(Exception):
    def __init__(self, code):
        super().__init__(code)
        self.code = code


def _drafts(request):
    out = []
    for item in request["inputs"]["lines"]:
        text = (item.get("description") or "").upper()
        account = next((acct for word, acct in KEYWORDS if word in text), DEFAULT_ACCOUNT)
        out.append({"item_ref": item["item_ref"], "kind": "EXPENSE", "account": account,
                    "offset_account": OFFSET_ACCOUNT, "memo": f"Suggested: {account}", "confidence": "0.80"})
    return {"drafts": out}


class MockA:
    """Deterministic keyword categorizer. ``mode='malformed'`` returns output that fails the schema."""
    provider = "MOCK_A"

    def __init__(self, mode="normal"):
        self.mode = mode
        self.calls = 0

    def invoke(self, request):
        self.calls += 1
        if self.mode == "malformed":
            return {"run_id": request["run_id"], "output": {"drafts": "not-a-list"}, "provider_meta": {"mock": "A"}}
        return {"run_id": request["run_id"], "output": _drafts(request), "provider_meta": {"mock": "A"}}


class MockB(MockA):
    """MockA behaviour plus a payload capture hook and an outage mode."""
    provider = "MOCK_B"

    def __init__(self, mode="normal"):
        super().__init__(mode)
        self.captured = []

    def invoke(self, request):
        self.captured.append(copy.deepcopy(request))
        if self.mode == "outage":
            self.calls += 1
            raise ProviderError("E-PROVIDER-UNAVAILABLE")
        res = super().invoke(request)
        res["provider_meta"] = {"mock": "B"}
        return res


class PaidAdapter:
    """OPENAI / CLAUDE: implement the interface; refuse before any network I/O while paid is disabled."""

    def __init__(self, provider, paid_enabled=False):
        self.provider = provider
        self.paid_enabled = paid_enabled
        self.network_calls = 0

    def invoke(self, request):
        if not self.paid_enabled:
            raise ProviderError("E-PAID-DISABLED")
        raise ProviderError("E-PAID-DISABLED")  # no paid integration exists in the MVP


def adapter_for(provider, **kw):
    if provider == "MOCK_A":
        return MockA(**kw)
    if provider == "MOCK_B":
        return MockB(**kw)
    if provider in ("OPENAI", "CLAUDE"):
        return PaidAdapter(provider)
    raise ProviderError("E-POL-PROVIDER")
