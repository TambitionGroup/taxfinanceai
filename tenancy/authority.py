"""Authority matrix for tenant actions (BRS-MVP 0.2 D-01, D-02; frozen by FSD 1.0 FU-35, D-04).

Every action belongs to OWNER, the CPA's role in every company. A client (TFAI-DEC-R1C-001) holds no action: what a client may
use is named tool by tool in ``tfai_tool.client_use``, and ``tfai_require`` lets a client pass only inside such a tool. The
matrix has its database mirror ``tfai_authority``; a test asserts that both are equal.
"""
from enum import Enum

from .errors import DomainError

ALL = OWNER = frozenset({"OWNER"})


class Action(str, Enum):
    MANAGE_MEMBERSHIP = "MANAGE_MEMBERSHIP"          # R0 membership administration; no tool uses it since WP-00
    MANAGE_SETTINGS = "MANAGE_SETTINGS"              # ledger, AI policy, profile
    PROPOSE_SETTINGS_CHANGE = "PROPOSE_SETTINGS_CHANGE"
    IMPORT_SOURCES = "IMPORT_SOURCES"                # sources and snapshots
    RUN_ACTIVE_SKILL = "RUN_ACTIVE_SKILL"
    EDIT_DRAFT = "EDIT_DRAFT"
    RECORD_POSTING_ATTESTATION = "RECORD_POSTING_ATTESTATION"
    RECORD_CPA_CONCLUSION = "RECORD_CPA_CONCLUSION"
    CONFIRM_PROPOSAL = "CONFIRM_PROPOSAL"            # confirm or reject
    ACTIVATE_SKILL = "ACTIVATE_SKILL"
    RELEASE_QUARANTINE = "RELEASE_QUARANTINE"
    RECORD_INVOICE_SEND = "RECORD_INVOICE_SEND"
    PREPARE_INVOICE_DELIVERY = "PREPARE_INVOICE_DELIVERY"  # FC-06.01/06.02 register + compare
    DRAFT_EXPORT = "DRAFT_EXPORT"
    FULL_EXPORT = "FULL_EXPORT"                      # incl. offboarding
    RAISE_EXCEPTION = "RAISE_EXCEPTION"              # FC-09.01 member raise (catalogue codes, own company)
    RESOLVE_EXCEPTION = "RESOLVE_EXCEPTION"          # FC-09.02 (INFO..MEDIUM)
    RESOLVE_EXCEPTION_HIGH = "RESOLVE_EXCEPTION_HIGH"  # FC-09.02 HIGH/CRITICAL: Owner only (FSD §5 name)
    RESOLVE_MATCH_DIFFERENCE = "RESOLVE_MATCH_DIFFERENCE"  # FC-03.09: Owner only
    RESET_COMPANY = "RESET_COMPANY"                  # FSD 1.0 FU-33: reset, archive and deletion of a company (S12)


MATRIX = {
    Action.MANAGE_MEMBERSHIP: OWNER,
    Action.MANAGE_SETTINGS: OWNER,
    Action.PROPOSE_SETTINGS_CHANGE: ALL,
    Action.IMPORT_SOURCES: ALL,
    Action.RUN_ACTIVE_SKILL: ALL,
    Action.EDIT_DRAFT: ALL,
    Action.RECORD_POSTING_ATTESTATION: ALL,
    Action.RECORD_CPA_CONCLUSION: ALL,  # the single user records the CPA's conclusion (FU-35)
    Action.CONFIRM_PROPOSAL: OWNER,
    Action.ACTIVATE_SKILL: OWNER,
    Action.RELEASE_QUARANTINE: OWNER,
    Action.RECORD_INVOICE_SEND: OWNER,
    Action.PREPARE_INVOICE_DELIVERY: ALL,
    Action.DRAFT_EXPORT: ALL,
    Action.FULL_EXPORT: OWNER,
    Action.RAISE_EXCEPTION: ALL,
    Action.RESOLVE_EXCEPTION: ALL,
    Action.RESOLVE_EXCEPTION_HIGH: OWNER,
    Action.RESOLVE_MATCH_DIFFERENCE: OWNER,
    Action.RESET_COMPANY: OWNER,
}

# OWNER_PENDING workspace: draft preparation only (BRS-MVP 0.2 authority matrix). FSD 0.3 §5 also
# permits resolving INFO/LOW/MEDIUM exceptions there (S02R-02); HIGH/CRITICAL stays Denied. Raising
# follows the source upload it accompanies (system raises already happen in a pending workspace).
PENDING_ALLOWED = frozenset(
    {Action.IMPORT_SOURCES, Action.EDIT_DRAFT, Action.DRAFT_EXPORT, Action.PROPOSE_SETTINGS_CHANGE,
     Action.RESOLVE_EXCEPTION, Action.RAISE_EXCEPTION}
)

assert set(MATRIX) == set(Action), "every action must have an authority row"


def require(tenant, action):
    """Raise DomainError unless ``tenant`` (TenantContext) may perform ``action``."""
    action = Action(action)
    if tenant is None:
        raise DomainError("E-NOT-FOUND")
    if tenant.role not in MATRIX[action]:
        raise DomainError("E-AUTH-ROLE")
    if tenant.workspace_state != "ACTIVE" and action not in PENDING_ALLOWED:
        raise DomainError("E-WS-PENDING")


def allowed(tenant, action):
    try:
        require(tenant, action)
        return True
    except DomainError:
        return False
