"""B-03: company, membership, invitations, first Owner, last-Owner protection.

All fixtures here use product paths only: Operator CLI for accounts and
entitlements, HTTP views and the SECURITY DEFINER functions for tenancy.
"""
import re
import threading
import time
import uuid

import psycopg
import pytest
from django.core.management import call_command
from django.core.management.base import CommandError
from django.test import Client

from tenancy import authority
from tenancy.context import TenantContext
from tenancy.errors import DomainError
from tenancy.models import AuditEvent

from .conftest import app_dsn, migrator_dsn, super_dsn, super_sql, synth_email
from .fixtures import app_tx, make_user, scalar

TOKEN_RE = re.compile(r'<code id="token">([^<]+)</code>')
FAKE_HASH = "0" * 64


# ---------------------------------------------------------------- helpers
def http(user):
    c = Client()
    c.force_login(user)
    return c


def grant(user, kind):
    call_command("tfai_entitlement", email=user.email, grant=kind)


def create_self(user, name):
    resp = http(user).post("/companies/new/", {"legal_name": name, "mode": "SELF"})
    assert resp.status_code == 302, resp.content
    return uuid.UUID(resp["Location"].strip("/").split("/")[-1])


def invite(owner, cid, email, role):
    resp = http(owner).post(f"/c/{cid}/invitations/", {"email": email, "role": role})
    assert resp.status_code == 200, resp.content
    return TOKEN_RE.search(resp.content.decode()).group(1)


def accept(user, token):
    return http(user).post("/invitations/accept/", {"token": token})


def membership_id(cid, user):
    return super_sql(
        "SELECT id FROM tfai_membership WHERE company_id = %s AND user_id = %s AND status = 'ACTIVE'", [cid, user.pk]
    )[0][0]


def db_call(user, company, sql, params):
    """Call a tenancy function as the runtime role with the given context."""
    with app_tx(user=user, company=company) as conn:
        return conn.execute(sql, params).fetchone()[0]


def code_of(excinfo):
    return excinfo.value.diag.message_primary


def error_code(resp):
    m = re.search(r"<code>(E-[A-Z-]+)</code>", resp.content.decode())
    return m.group(1) if m else None


def active_owners(cid):
    return super_sql(
        "SELECT count(*) FROM tfai_membership WHERE company_id = %s AND role = 'OWNER' AND status = 'ACTIVE'", [cid]
    )[0][0]


def tenant(role, state="ACTIVE"):
    return TenantContext(company_id=uuid.uuid4(), company_name="x", workspace_state=state, role=role, membership_id=1)


# ---------------------------------------------------------------- fixture FX-M01
@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_b03")
    labels = ("OWNER-A", "USER-A", "CPA-AB", "USER-B", "OWNER-B", "USER-X", "OWNER-C", "NOENT", "OWNER-A2", "OUTSIDER")
    u = {k: make_user(k, tmp) for k in labels}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    grant(u["CPA-AB"], "CPA_CLIENT_CREATE")
    a = create_self(u["OWNER-A"], "CO-A Synthetic Ltd")
    b = create_self(u["OWNER-B"], "CO-B Synthetic Inc")
    for cid, owner, members in ((a, "OWNER-A", (("USER-A", "USER"), ("CPA-AB", "CPA"))),
                                (b, "OWNER-B", (("USER-B", "USER"), ("CPA-AB", "CPA")))):
        for label, role in members:
            assert accept(u[label], invite(u[owner], cid, u[label].email, role)).status_code == 302
    return {"u": u, "A": a, "B": b}


# ---------------------------------------------------------------- T01-14 clean install catalog
@pytest.mark.tid("T01-14")
def test_clean_install_security_catalog(fx):
    roles = dict(
        (r[0], r[1:])
        for r in super_sql(
            "SELECT rolname, rolsuper, rolbypassrls, rolcanlogin, rolcreaterole, rolcreatedb FROM pg_roles "
            "WHERE rolname IN ('tfai_app', 'tfai_migrator', 'tfai_svc')"
        )
    )
    assert roles == {
        "tfai_app": (False, False, True, False, False),
        "tfai_migrator": (False, False, True, False, False),
        "tfai_svc": (False, False, False, False, False),
    }
    tenant_tables = {"tfai_company", "tfai_membership", "tfai_invitation", "tfai_entitlement", "tfai_audit_event",
                     "tfai_exception", "tfai_source_record", "tfai_source_text",  # B-04/B-08
                     "tfai_source_batch", "tfai_drive_root", "tfai_verification_receipt", "tfai_custody_binding",
                     "tfai_custody_observation",  # H-2 I-1
                     "tfai_sweep_run",  # H-2 I-2
                     "tfai_export", "tfai_export_item", "tfai_export_destination", "tfai_export_entry",
                     "tfai_export_readback", "tfai_export_completion",  # H-2 I-3
                     "tfai_backup_attestation", "tfai_backup_coverage",  # H-2 I-4
                     "tfai_account", "tfai_csv_mapping", "tfai_statement", "tfai_txn_line", "tfai_economic_event",
                     "tfai_event_member", "tfai_manual_record", "tfai_manual_match",  # B-05
                     "tfai_profile_version", "tfai_ledger_designation", "tfai_proposal", "tfai_proposal_version",
                     "tfai_validity_event", "tfai_confirmation", "tfai_posting_attestation",  # B-06
                     "tfai_ledger_snapshot", "tfai_ledger_row", "tfai_readback",  # B-07
                     "tfai_skill_version", "tfai_skill_activation", "tfai_provider_policy", "tfai_task",
                     "tfai_task_run",  # B-10
                     "tfai_template_activation", "tfai_workpaper", "tfai_workpaper_line", "tfai_cpa_conclusion",  # B-13
                     "tfai_invoice_of_record", "tfai_delivery_comparison", "tfai_invoice_delivery",
                     "tfai_delivery_attestation",  # B-15
                     "tfai_task_checkpoint",  # B-17
                     "tfai_settings_change_request",  # B-18
                     "tfai_company_quarantine", "tfai_release_disposition", "tfai_release_check",  # B-19
                     "tfai_restore_obligation",  # REV-012 D06D-R01
                     "tfai_offboarding", "tfai_custody_event"}  # B-20
    rls = dict(
        (r[0], (r[1], r[2]))
        for r in super_sql(
            "SELECT relname, relrowsecurity, relforcerowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace "
            "WHERE n.nspname = 'public' AND c.relkind = 'r' AND relname LIKE 'tfai\\_%%'"
        )
    )
    for t in tenant_tables:
        assert rls[t] == (True, True), t
    # Only non-tenant tables are without RLS: the instance singleton and the R-GLOBAL currency reference.
    globals_ = {"tfai_instance", "tfai_currency", "tfai_authority", "tfai_tool", "tfai_connection",
                "tfai_exception_subject", "tfai_skill_template", "tfai_clock_override", "tfai_evidence_ref_key",
                "tfai_product_template", "tfai_checklist_item", "tfai_secret_sentinel",
                "tfai_dcr_day", "tfai_rollback", "tfai_rollback_item",  # H-2 I-4: instance-level, Operator only
                "tfai_drill_receipt", "tfai_compliance_event", "tfai_deployment", "tfai_admission",
                "tfai_web_login", "tfai_web_session",  # H-2 I-5: instance-level, Operator or Worker only
                "tfai_op_operation", "tfai_op_operation_txn", "tfai_drill_execution",  # REV-023: Operator only
                "tfai_call_entry",  # REV-023: written and read only by the SECURITY DEFINER channel entry steps
                "tfai_channel_key", "tfai_channel_nonce",  # REV-024: the MCP grant-proof key and used nonces
                "tfai_phase1_waiver"}  # DEV-06H H-03: instance-level, Operator only
    assert set(rls) - tenant_tables == globals_
    assert all(rls[t] == (False, False) for t in globals_)
    assert super_sql("SELECT count(*) FROM information_schema.role_table_grants WHERE grantee = 'tfai_app' "
                     "AND table_name = 'tfai_connection'") == [(0,)]  # read only through tfai_api_authn
    assert super_sql("SELECT privilege_type FROM information_schema.role_table_grants WHERE grantee = 'tfai_app' "
                     "AND table_name = 'tfai_currency'") == [("SELECT",)]
    assert super_sql("SELECT count(*) FROM pg_policies WHERE schemaname = 'public' AND 'public' = ANY(roles)")[0][0] == 0
    funcs = super_sql(
        "SELECT p.proname, pg_get_userbyid(p.proowner), p.proconfig, "
        "has_function_privilege('public', p.oid, 'EXECUTE') AS public_exec "
        "FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.prosecdef"
    )
    names = {f[0] for f in funcs}
    assert {"tfai_ctx_company_id", "tfai_ctx_role", "tfai_create_company", "tfai_create_client_company",
            "tfai_invite_member", "tfai_accept_invitation", "tfai_change_membership", "tfai_require_actor"} <= names
    for name, owner, config, public_exec in funcs:
        assert owner == "tfai_svc", name
        assert config == ["search_path=pg_catalog, pg_temp"], (name, config)
    # No PUBLIC EXECUTE on any product function (ACL check, independent of role membership).
    acl_public = super_sql(
        "SELECT p.proname FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace "
        "WHERE n.nspname = 'public' AND p.proname LIKE 'tfai\\_%%' "
        "AND (p.proacl IS NULL OR EXISTS (SELECT 1 FROM aclexplode(p.proacl) a WHERE a.grantee = 0))"
    )
    assert acl_public == []
    assert super_sql("SELECT count(*) FROM pg_class WHERE relowner = 'tfai_app'::regrole")[0][0] == 0
    assert super_sql("SELECT has_schema_privilege('tfai_app', 'public', 'CREATE'), "
                     "has_schema_privilege('tfai_svc', 'public', 'CREATE')")[0] == (False, False)
    # Role membership: migrator may SET ROLE tfai_svc but does not inherit it.
    assert super_sql(
        "SELECT inherit_option, set_option FROM pg_auth_members WHERE roleid = 'tfai_svc'::regrole "
        "AND member = 'tfai_migrator'::regrole"
    ) == [(False, True)]
    assert super_sql("SELECT count(*) FROM pg_auth_members WHERE member = 'tfai_app'::regrole")[0][0] == 0


# ---------------------------------------------------------------- T01-16 / T01-17 creation entitlement
@pytest.mark.tid("T01-17")
def test_first_company_entitled_user_becomes_sole_owner(fx):
    u = fx["u"]["OWNER-A"]
    with app_tx(user=u, company=fx["A"]) as conn:
        assert conn.execute("SELECT workspace_state, created_by_id FROM tfai_company").fetchall() == [("ACTIVE", u.pk)]
        owners = conn.execute("SELECT user_id, identity_assurance FROM tfai_membership WHERE role = 'OWNER'").fetchall()
        assert owners == [(u.pk, "COMPANY_CREATOR")]
        assert scalar(conn, "SELECT count(*) FROM tfai_audit_event WHERE action = 'COMPANY_CREATED'") == 1


@pytest.mark.tid("T01-16")
def test_creation_requires_installation_entitlement(fx):
    u = fx["u"]
    for label in ("NOENT", "USER-A"):
        resp = http(u[label]).post("/companies/new/", {"legal_name": "Denied Co", "mode": "SELF"})
        assert resp.status_code == 403 and error_code(resp) == "E-AUTH-ENTITLEMENT"
        resp = http(u[label]).post("/companies/new/", {"legal_name": "Denied", "mode": "CPA_CLIENT",
                                                       "owner_email": synth_email("someone")})
        assert resp.status_code == 403 and error_code(resp) == "E-AUTH-ENTITLEMENT"
    # CPA entitlement does not allow creating an ACTIVE company.
    resp = http(u["CPA-AB"]).post("/companies/new/", {"legal_name": "CPA Own Co", "mode": "SELF"})
    assert resp.status_code == 403 and error_code(resp) == "E-AUTH-ENTITLEMENT"
    # Owner of a company without the entitlement cannot create another one.
    resp = http(u["OWNER-A2"]).post("/companies/new/", {"legal_name": "X", "mode": "SELF"})
    assert error_code(resp) == "E-AUTH-ENTITLEMENT"
    assert AuditEvent.objects.using("operator").filter(
        action="DENY_CREATE_COMPANY", actor_user_id=u["NOENT"].pk).count() == 1


@pytest.mark.tid("T01-16")
def test_entitlement_cannot_be_self_granted(fx):
    with pytest.raises(psycopg.errors.InsufficientPrivilege):
        with app_tx(user=fx["u"]["NOENT"]) as conn:
            conn.execute("INSERT INTO tfai_entitlement (user_id, kind) VALUES (%s, 'COMPANY_CREATE')", [fx["u"]["NOENT"].pk])
    with app_tx(user=fx["u"]["NOENT"]) as conn:
        assert scalar(conn, "SELECT count(*) FROM tfai_entitlement") == 0
    with app_tx(user=fx["u"]["CPA-AB"]) as conn:  # own entitlements only
        assert conn.execute("SELECT kind FROM tfai_entitlement").fetchall() == [("CPA_CLIENT_CREATE",)]


# ---------------------------------------------------------------- T01-07 / T01-08 CPA client and first Owner
@pytest.fixture(scope="module")
def client_co(fx):
    u = fx["u"]
    resp = http(u["CPA-AB"]).post("/companies/new/", {"legal_name": "CO-C Synthetic Client", "mode": "CPA_CLIENT",
                                                      "owner_email": u["OWNER-C"].email})
    assert resp.status_code == 200
    token = TOKEN_RE.search(resp.content.decode()).group(1)
    cid = uuid.UUID(re.search(r'href="/c/([0-9a-f-]+)/"', resp.content.decode()).group(1))
    return {"C": cid, "token": token}


@pytest.mark.tid("T01-07.1")
def test_cpa_client_is_owner_pending_with_cpa_membership_only(fx, client_co):
    cpa = fx["u"]["CPA-AB"]
    with app_tx(user=cpa, company=client_co["C"]) as conn:
        assert scalar(conn, "SELECT workspace_state FROM tfai_company") == "OWNER_PENDING"
        assert conn.execute("SELECT user_id, role, status FROM tfai_membership").fetchall() == [(cpa.pk, "CPA", "ACTIVE")]
        inv = conn.execute("SELECT kind, role, intended_email, consumed_at FROM tfai_invitation").fetchall()
        assert inv == [("FIRST_OWNER", "OWNER", fx["u"]["OWNER-C"].email, None)]
    page = http(cpa).get(f"/c/{client_co['C']}/").content.decode()
    assert "OWNER_PENDING" in page and "draft preparation only" in page
    # Token is never stored in plaintext.
    assert super_sql("SELECT count(*) FROM tfai_invitation WHERE token_sha256 = %s", [client_co["token"]])[0][0] == 0


@pytest.mark.tid("T01-07.1")
def test_cpa_confirmation_denied_by_authority_matrix(fx, client_co):
    resp = http(fx["u"]["CPA-AB"]).get(f"/c/{client_co['C']}/")
    t = resp.wsgi_request.tenant
    assert (t.role, t.workspace_state) == ("CPA", "OWNER_PENDING")
    with pytest.raises(DomainError) as e:
        authority.require(t, authority.Action.CONFIRM_PROPOSAL)
    assert e.value.code == "E-AUTH-ROLE"


@pytest.mark.tid("T01-09")
def test_invitation_negative_paths(fx, client_co):
    u = fx["u"]
    token = client_co["token"]
    before = super_sql("SELECT count(*) FROM tfai_membership WHERE company_id = %s", [client_co["C"]])[0][0]
    # Wrong authenticated user, including the issuing CPA from its own account.
    for label in ("USER-X", "CPA-AB", "OWNER-A"):
        resp = accept(u[label], token)
        assert error_code(resp) in ("E-INV-RECIPIENT", "E-INV-MEMBER"), label
    assert error_code(accept(u["CPA-AB"], token)) == "E-INV-RECIPIENT"
    # Unknown / garbage token.
    assert error_code(accept(u["OWNER-C"], "not-a-real-token")) == "E-INV-INVALID"
    assert super_sql("SELECT count(*) FROM tfai_membership WHERE company_id = %s", [client_co["C"]])[0][0] == before
    # CPA cannot name itself as the first Owner.
    resp = http(u["CPA-AB"]).post("/companies/new/", {"legal_name": "Self Client", "mode": "CPA_CLIENT",
                                                      "owner_email": u["CPA-AB"].email})
    assert error_code(resp) == "E-INV-SELF"


@pytest.mark.tid("T01-08.1")
def test_intended_recipient_becomes_first_owner_atomically(fx, client_co):
    u = fx["u"]
    c = http(u["OWNER-C"])
    resp = c.post("/invitations/accept/", {"token": client_co["token"]})
    assert resp.status_code == 302 and resp["Location"] == f"/c/{client_co['C']}/"
    with app_tx(user=u["OWNER-C"], company=client_co["C"]) as conn:
        assert scalar(conn, "SELECT workspace_state FROM tfai_company") == "ACTIVE"
        rows = conn.execute("SELECT user_id, role, identity_assurance, granted_by_id FROM tfai_membership "
                            "WHERE status = 'ACTIVE' ORDER BY role").fetchall()
        assert rows == [(u["CPA-AB"].pk, "CPA", "COMPANY_CREATOR", None),
                        (u["OWNER-C"].pk, "OWNER", "INVITE_TOKEN_ONLY", u["CPA-AB"].pk)]
        assert conn.execute("SELECT consumed_by_id FROM tfai_invitation").fetchall() == [(u["OWNER-C"].pk,)]
    page = c.get(f"/c/{client_co['C']}/")
    t = page.wsgi_request.tenant
    authority.require(t, authority.Action.CONFIRM_PROPOSAL)  # Owner can confirm (guard level)
    html = page.content.decode()
    assert "INVITE_TOKEN_ONLY" in html and u["CPA-AB"].email in html  # R-MVP-09 visibility to the Owner
    # Replay of the consumed token (T01-09).
    assert error_code(accept(u["OWNER-C"], client_co["token"])) == "E-INV-INVALID"
    assert error_code(accept(u["USER-X"], client_co["token"])) == "E-INV-INVALID"


@pytest.mark.tid("T01-09")
def test_expired_and_self_promotion_invitations(fx):
    u = fx["u"]
    token = invite(u["OWNER-A"], fx["A"], u["OUTSIDER"].email, "USER")
    # Test-only time travel (no product path may alter an invitation).
    super_sql("UPDATE tfai_invitation SET expires_at = now() - interval '1 minute' WHERE intended_email = %s",
              [u["OUTSIDER"].email])
    assert error_code(accept(u["OUTSIDER"], token)) == "E-INV-EXPIRED"
    # Existing USER accepting an OWNER invitation for their own email: no self-promotion.
    token = invite(u["OWNER-A"], fx["A"], u["USER-A"].email, "OWNER")
    assert error_code(accept(u["USER-A"], token)) == "E-INV-MEMBER"
    with app_tx(user=u["USER-A"], company=fx["A"]) as conn:
        assert scalar(conn, "SELECT role FROM tfai_membership WHERE user_id = %s AND status = 'ACTIVE'", [u["USER-A"].pk]) == "USER"


# ---------------------------------------------------------------- T01-10 / T01-13 authority on membership changes
@pytest.mark.tid("T01-10")
def test_non_owners_cannot_grant_revoke_or_change_roles(fx):
    u, a = fx["u"], fx["A"]
    owner_mid = membership_id(a, u["OWNER-A"])
    for label in ("USER-A", "CPA-AB"):
        c = http(u[label])
        assert error_code(c.post(f"/c/{a}/invitations/", {"email": synth_email("n"), "role": "USER"})) == "E-AUTH-ROLE"
        assert error_code(c.post(f"/c/{a}/members/{owner_mid}/", {"action": "REVOKE"})) == "E-AUTH-ROLE"
        assert error_code(c.post(f"/c/{a}/members/{owner_mid}/", {"action": "CHANGE_ROLE", "new_role": "USER"})) == "E-AUTH-ROLE"
        own = membership_id(a, u[label])
        assert error_code(c.post(f"/c/{a}/members/{own}/", {"action": "CHANGE_ROLE", "new_role": "OWNER"})) == "E-AUTH-ROLE"
    assert active_owners(a) == 1
    assert AuditEvent.objects.using("operator").filter(action="DENY_CHANGE_MEMBERSHIP").count() == 0  # company-scoped
    with app_tx(user=u["OWNER-A"], company=a) as conn:
        assert scalar(conn, "SELECT count(*) FROM tfai_audit_event WHERE action = 'DENY_CHANGE_MEMBERSHIP'") >= 6


@pytest.mark.tid("T01-10")
def test_owner_self_role_change_and_last_owner_removal_denied(fx):
    u, a = fx["u"], fx["A"]
    c = http(u["OWNER-A"])
    mid = membership_id(a, u["OWNER-A"])
    assert error_code(c.post(f"/c/{a}/members/{mid}/", {"action": "CHANGE_ROLE", "new_role": "USER"})) == "E-AUTH-SELF-ROLE"
    assert error_code(c.post(f"/c/{a}/members/{mid}/", {"action": "REVOKE"})) == "E-AUTH-LAST-OWNER"
    assert active_owners(a) == 1


@pytest.mark.tid("T01-13")
@pytest.mark.parametrize("bad_role", ["STAFF", "REVIEWER", "AUDITOR", "APPROVER", "owner", "", "ADMIN"])
def test_role_enum_is_exactly_owner_user_cpa(fx, bad_role):
    u, a = fx["u"], fx["A"]
    c = http(u["OWNER-A"])
    assert error_code(c.post(f"/c/{a}/invitations/", {"email": synth_email("r"), "role": bad_role})) == "E-ROLE-INVALID"
    mid = membership_id(a, u["USER-A"])
    assert error_code(c.post(f"/c/{a}/members/{mid}/", {"action": "CHANGE_ROLE", "new_role": bad_role})) == "E-ROLE-INVALID"
    with pytest.raises(psycopg.Error) as e:
        db_call(u["OWNER-A"], a, "SELECT tfai_invite_member(%s, %s, %s, %s, 24)", [a, synth_email("r"), bad_role, FAKE_HASH])
    assert code_of(e) == "E-ROLE-INVALID"
    with pytest.raises(psycopg.Error) as e:
        db_call(u["OWNER-A"], a, "SELECT tfai_change_membership(%s, %s, 'CHANGE_ROLE', %s)", [a, mid, bad_role])
    assert code_of(e) == "E-ROLE-INVALID"


@pytest.mark.tid("T01-13")
def test_role_check_constraints_reject_fourth_role_even_for_superuser(fx):
    with pytest.raises(psycopg.errors.CheckViolation):
        super_sql("UPDATE tfai_membership SET role = 'AUDITOR' WHERE company_id = %s", [fx["A"]])


# ---------------------------------------------------------------- T01-11 grant then revoke
@pytest.mark.tid("T01-11")
def test_owner_grants_then_revokes_access_effective_next_request(fx):
    u, a = fx["u"], fx["A"]
    x = http(u["USER-X"])
    assert x.get(f"/c/{a}/").status_code == 404
    assert accept(u["USER-X"], invite(u["OWNER-A"], a, u["USER-X"].email, "USER")).status_code == 302
    assert x.get(f"/c/{a}/").status_code == 200
    mid = membership_id(a, u["USER-X"])
    assert http(u["OWNER-A"]).post(f"/c/{a}/members/{mid}/", {"action": "REVOKE"}).status_code == 302
    assert x.get(f"/c/{a}/").status_code == 404  # same session, next request
    with app_tx(user=u["USER-X"], company=a) as conn:  # database layer agrees
        assert scalar(conn, "SELECT public.tfai_ctx_company_id()") is None
        assert scalar(conn, "SELECT count(*) FROM tfai_company") == 0
    # Other members unaffected; history preserved (REVOKED row kept).
    assert http(u["USER-A"]).get(f"/c/{a}/").status_code == 200
    assert super_sql("SELECT status FROM tfai_membership WHERE id = %s", [mid]) == [("REVOKED",)]


# ---------------------------------------------------------------- T01-18 listing
@pytest.mark.tid("T01-18")
def test_member_listing_and_management_visibility(fx):
    u, a = fx["u"], fx["A"]
    owner_page = http(u["OWNER-A"]).get(f"/c/{a}/").content.decode()
    for label in ("OWNER-A", "USER-A", "CPA-AB"):
        assert u[label].email in owner_page
    assert "Revoke</button>" in owner_page and "Create invitation" in owner_page and "Invitations</h2>" in owner_page
    for label in ("USER-A", "CPA-AB"):
        page = http(u[label]).get(f"/c/{a}/").content.decode()
        assert u["OWNER-A"].email in page
        assert "Revoke</button>" not in page and "Create invitation" not in page
    with app_tx(user=u["USER-A"], company=a) as conn:  # invitations: Owner or creator only
        assert scalar(conn, "SELECT count(*) FROM tfai_invitation") == 0
    with app_tx(user=u["OWNER-A"], company=a) as conn:
        assert scalar(conn, "SELECT count(*) FROM tfai_invitation") >= 2
        with pytest.raises(psycopg.errors.InsufficientPrivilege):
            conn.execute("SELECT token_sha256 FROM tfai_invitation")
    with app_tx(user=u["OUTSIDER"], company=a) as conn:
        assert scalar(conn, "SELECT count(*) FROM tfai_membership") == 0


# ---------------------------------------------------------------- T01-19 unauthorized function calls
@pytest.mark.tid("T01-19")
def test_unauthorized_function_calls(fx):
    u, a, b = fx["u"], fx["A"], fx["B"]
    mid_b_user = membership_id(b, u["USER-B"])
    cases = [
        # (actor, context company, sql, params, expected)
        (u["OWNER-A"], a, "SELECT tfai_change_membership(%s, %s, 'REVOKE', NULL)", [b, mid_b_user], "E-NOT-FOUND"),
        (u["OWNER-A"], b, "SELECT tfai_change_membership(%s, %s, 'REVOKE', NULL)", [b, mid_b_user], "E-NOT-FOUND"),
        (u["OWNER-A"], a, "SELECT tfai_change_membership(%s, %s, 'REVOKE', NULL)", [a, mid_b_user], "E-NOT-FOUND"),
        (u["OWNER-A"], a, "SELECT tfai_invite_member(%s, %s, 'USER', %s, 24)", [b, synth_email("z"), FAKE_HASH], "E-NOT-FOUND"),
        (u["USER-A"], a, "SELECT tfai_invite_member(%s, %s, 'USER', %s, 24)", [a, synth_email("z"), FAKE_HASH], "E-AUTH-ROLE"),
        (None, None, "SELECT tfai_create_company(%s)", ["Anon Co"], "E-AUTH-REQUIRED"),
        (None, None, "SELECT tfai_accept_invitation(%s)", [FAKE_HASH], "E-AUTH-REQUIRED"),
        (u["OWNER-A"], a, "SELECT tfai_invite_member(%s, %s, 'USER', %s, 24)", [a, synth_email("z"), "short"], "E-INPUT-TOKEN"),
        (u["OWNER-A"], a, "SELECT tfai_invite_member(%s, %s, 'USER', %s, 9999)", [a, synth_email("z"), FAKE_HASH], "E-INPUT-TTL"),
    ]
    for actor, ctx, sql, params, expected in cases:
        with pytest.raises(psycopg.Error) as e:
            db_call(actor, ctx, sql, params)
        assert code_of(e) == expected, (sql, params, code_of(e))
    # Malformed context.
    with pytest.raises(psycopg.Error) as e:
        with app_tx(raw_user="1 OR 1=1", raw_company=str(a)) as conn:
            conn.execute("SELECT tfai_create_company('x')")
    assert code_of(e) == "E-AUTH-REQUIRED"
    # Roles without EXECUTE (migrator / Operator) cannot call the functions at all.
    with psycopg.connect(migrator_dsn()) as conn:
        with pytest.raises(psycopg.errors.InsufficientPrivilege):
            conn.execute("SELECT tfai_create_company('Operator Co')")


@pytest.mark.tid("T01-19")
def test_revoked_owner_cannot_act(fx, tmp_path):
    u = fx["u"]
    cid = create_self(u["OWNER-B"], "CO-R Synthetic")
    assert accept(u["OWNER-A2"], invite(u["OWNER-B"], cid, u["OWNER-A2"].email, "OWNER")).status_code == 302
    mid_a2 = membership_id(cid, u["OWNER-A2"])
    mid_b = membership_id(cid, u["OWNER-B"])
    assert http(u["OWNER-B"]).post(f"/c/{cid}/members/{mid_a2}/", {"action": "REVOKE"}).status_code == 302
    with pytest.raises(psycopg.Error) as e:  # forged context after revocation
        db_call(u["OWNER-A2"], cid, "SELECT tfai_change_membership(%s, %s, 'REVOKE', NULL)", [cid, mid_b])
    assert code_of(e) == "E-NOT-FOUND"
    assert active_owners(cid) == 1


# ---------------------------------------------------------------- T01-20 concurrent last-Owner
def _two_owner_company(fx, name):
    u = fx["u"]
    cid = create_self(u["OWNER-B"], name)
    assert accept(u["OWNER-A2"], invite(u["OWNER-B"], cid, u["OWNER-A2"].email, "OWNER")).status_code == 302
    return cid, membership_id(cid, u["OWNER-B"]), membership_id(cid, u["OWNER-A2"])


def _race(fx, cid, first, second):
    """``first`` holds its transaction open; ``second`` must block on the company lock."""
    u = fx["u"]
    out = {}
    c1 = psycopg.connect(app_dsn())
    c1.execute("SELECT set_config('app.user_id', %s, true), set_config('app.company_id', %s, true)", [str(first[0].pk), str(cid)])
    c1.execute("SELECT tfai_change_membership(%s, %s, 'REVOKE', NULL)", [cid, first[1]])

    def run_second():
        try:
            with psycopg.connect(app_dsn()) as c2:
                with c2.transaction():
                    c2.execute("SELECT set_config('app.user_id', %s, true), set_config('app.company_id', %s, true)",
                               [str(second[0].pk), str(cid)])
                    out["pid"] = c2.info.backend_pid
                    c2.execute("SELECT tfai_change_membership(%s, %s, 'REVOKE', NULL)", [cid, second[1]])
            out["result"] = "OK"
        except psycopg.Error as exc:
            out["result"] = exc.diag.message_primary

    t = threading.Thread(target=run_second)
    t.start()
    waited = False
    for _ in range(100):
        time.sleep(0.05)
        if "pid" in out and super_sql("SELECT wait_event_type FROM pg_stat_activity WHERE pid = %s", [out["pid"]]) == [("Lock",)]:
            waited = True
            break
    c1.commit()
    c1.close()
    t.join(10)
    return waited, out.get("result")


@pytest.mark.tid("T01-20")
def test_concurrent_mutual_revocation_leaves_one_owner(fx):
    u = fx["u"]
    cid, mid_b, mid_a2 = _two_owner_company(fx, "CO-RACE-1")
    waited, second = _race(fx, cid, (u["OWNER-B"], mid_a2), (u["OWNER-A2"], mid_b))
    assert waited, "second transaction never blocked on the company row lock"
    assert second == "E-AUTH-ROLE"  # OWNER-A2 was revoked while it waited
    assert active_owners(cid) == 1


@pytest.mark.tid("T01-20")
def test_concurrent_self_revocation_leaves_one_owner(fx):
    u = fx["u"]
    cid, mid_b, mid_a2 = _two_owner_company(fx, "CO-RACE-2")
    waited, second = _race(fx, cid, (u["OWNER-B"], mid_b), (u["OWNER-A2"], mid_a2))
    assert waited
    assert second == "E-AUTH-LAST-OWNER"
    assert active_owners(cid) == 1


@pytest.mark.tid("T01-20")
def test_backstop_rejects_ownerless_active_company_at_commit(fx):
    cid, mid_b, mid_a2 = _two_owner_company(fx, "CO-RACE-3")
    with pytest.raises(psycopg.Error, match="E-AUTH-LAST-OWNER"):
        super_sql("UPDATE tfai_membership SET status = 'REVOKED' WHERE company_id = %s", [cid])
    assert active_owners(cid) == 2


# ---------------------------------------------------------------- T01-21 pending workspace guard
@pytest.mark.tid("T01-21")
def test_pending_workspace_is_draft_preparation_only():
    A = authority.Action
    for role in ("OWNER", "USER", "CPA"):
        t = tenant(role, "OWNER_PENDING")
        for action in (A.CONFIRM_PROPOSAL, A.ACTIVATE_SKILL, A.RECORD_POSTING_ATTESTATION, A.RELEASE_QUARANTINE,
                       A.RECORD_INVOICE_SEND, A.FULL_EXPORT, A.MANAGE_MEMBERSHIP, A.MANAGE_SETTINGS,
                       A.RUN_ACTIVE_SKILL, A.RECORD_CPA_CONCLUSION):
            assert not authority.allowed(t, action), (role, action)
        for action in (A.IMPORT_SOURCES, A.EDIT_DRAFT, A.DRAFT_EXPORT):
            assert authority.allowed(t, action), (role, action)


@pytest.mark.tid("T01-21")
def test_pending_workspace_database_guard(fx, tmp_path):
    """Even a (forged) Owner membership in an OWNER_PENDING company cannot invite or manage."""
    u = fx["u"]
    resp = http(u["CPA-AB"]).post("/companies/new/", {"legal_name": "CO-P Pending", "mode": "CPA_CLIENT",
                                                      "owner_email": synth_email("pending-owner")})
    cid = uuid.UUID(re.search(r'href="/c/([0-9a-f-]+)/"', resp.content.decode()).group(1))
    cpa_mid = membership_id(cid, u["CPA-AB"])
    with pytest.raises(psycopg.Error) as e:
        db_call(u["CPA-AB"], cid, "SELECT tfai_invite_member(%s, %s, 'USER', %s, 24)", [cid, synth_email("p"), FAKE_HASH])
    assert code_of(e) == "E-AUTH-ROLE"
    super_sql("INSERT INTO tfai_membership (company_id, user_id, role, status, identity_assurance) "
              "VALUES (%s, %s, 'OWNER', 'ACTIVE', 'COMPANY_CREATOR')", [cid, u["OUTSIDER"].pk])  # test-only forgery
    with pytest.raises(psycopg.Error) as e:
        db_call(u["OUTSIDER"], cid, "SELECT tfai_invite_member(%s, %s, 'USER', %s, 24)", [cid, synth_email("p"), FAKE_HASH])
    assert code_of(e) == "E-WS-PENDING"
    with pytest.raises(psycopg.Error) as e:
        db_call(u["OUTSIDER"], cid, "SELECT tfai_change_membership(%s, %s, 'REVOKE', NULL)", [cid, cpa_mid])
    assert code_of(e) == "E-WS-PENDING"


@pytest.mark.tid("T01-12")
def test_no_self_registration_route(fx):
    c = Client()
    for path in ("/accounts/signup/", "/accounts/register/", "/register/", "/signup/"):
        assert c.get(path).status_code == 404


@pytest.mark.tid("T01-16")
def test_operator_entitlement_revocation_and_audit(fx, tmp_path):
    u = make_user("ENT-REV", tmp_path)
    grant(u, "COMPANY_CREATE")
    create_self(u, "CO-ENT Synthetic")
    call_command("tfai_entitlement", email=u.email, revoke="COMPANY_CREATE")
    resp = http(u).post("/companies/new/", {"legal_name": "Second", "mode": "SELF"})
    assert error_code(resp) == "E-AUTH-ENTITLEMENT"
    ops = AuditEvent.objects.using("operator").filter(actor_kind="OPERATOR", subject_ref=f"user:{u.pk}")
    assert sorted(ops.values_list("action", flat=True)) == ["ENTITLEMENT_GRANTED", "ENTITLEMENT_REVOKED", "USER_PROVISIONED"]


# ---------------------------------------------------------------- C-01 / C-08 account deactivation
def account(user, flag):
    call_command("tfai_account", email=user.email, **{flag: True})


def is_active(user):
    return super_sql("SELECT is_active FROM auth_user WHERE id = %s", [user.pk])[0][0]


def sessions_of(user):
    from django.contrib.sessions.models import Session

    return [s for s in Session.objects.using("operator").all() if s.get_decoded().get("_auth_user_id") == str(user.pk)]


def operator_actions(user):
    return sorted(
        AuditEvent.objects.using("operator")
        .filter(actor_kind="OPERATOR", subject_ref=f"user:{user.pk}", action__startswith="ACCOUNT_")
        .values_list("action", flat=True)
    )


def owner_company(tmp_path, label, extra_owners=()):
    owner = make_user(label, tmp_path)
    grant(owner, "COMPANY_CREATE")
    cid = create_self(owner, f"CO-{label} Synthetic")
    others = []
    for x in extra_owners:
        o = make_user(x, tmp_path)
        assert accept(o, invite(owner, cid, o.email, "OWNER")).status_code == 302
        others.append(o)
    return cid, owner, others


@pytest.mark.tid("T01-29")
def test_deactivating_last_active_account_owner_is_refused(fx, tmp_path):
    cid, owner, (inactive_owner,) = owner_company(tmp_path, "OWNER-S", ("OWNER-I",))
    account(inactive_owner, "deactivate")  # allowed: OWNER-S keeps an active account
    assert is_active(inactive_owner) is False
    with pytest.raises(CommandError, match="E-AUTH-LAST-OWNER-ACCOUNT"):
        account(owner, "deactivate")  # the remaining Owner's account is inactive
    assert is_active(owner) is True
    assert operator_actions(owner) == []
    assert active_owners(cid) == 2


@pytest.mark.tid("T01-29")
def test_membership_change_leaving_only_inactive_account_owners_is_refused(fx, tmp_path):
    cid, owner_a, (owner_2, owner_3) = owner_company(tmp_path, "OWNER-P", ("OWNER-2", "OWNER-3"))
    account(owner_2, "deactivate")
    resp = http(owner_3).post(f"/c/{cid}/members/{membership_id(cid, owner_a)}/", {"action": "REVOKE"})
    assert resp.status_code == 302  # OWNER-3 (active account) remains
    with pytest.raises(psycopg.Error) as e:
        db_call(owner_3, cid, "SELECT tfai_change_membership(%s, %s, 'REVOKE', NULL)", [cid, membership_id(cid, owner_3)])
    assert code_of(e) == "E-AUTH-LAST-OWNER"
    assert active_owners(cid) == 2  # OWNER-2 (inactive account) and OWNER-3


@pytest.mark.tid("T01-29")
def test_backstop_rejects_direct_deactivation_of_last_active_account_owner(fx, tmp_path):
    cid, owner, (inactive_owner,) = owner_company(tmp_path, "OWNER-Q", ("OWNER-J",))
    super_sql("UPDATE auth_user SET is_active = false WHERE id = %s", [inactive_owner.pk])
    with pytest.raises(psycopg.Error, match="E-AUTH-LAST-OWNER"):
        super_sql("UPDATE auth_user SET is_active = false WHERE id = %s", [owner.pk])
    assert is_active(owner) is True
    with pytest.raises(psycopg.Error, match="E-AUTH-LAST-OWNER"):  # membership path counts accounts too
        super_sql("UPDATE tfai_membership SET status = 'REVOKED' WHERE company_id = %s AND user_id = %s", [cid, owner.pk])
    assert active_owners(cid) == 2


@pytest.mark.tid("T01-27")
def test_operator_deactivation_ends_sessions_and_reactivation_restores_sign_in_only(fx, tmp_path):
    cid, owner, _ = owner_company(tmp_path, "OWNER-X")
    user_x = make_user("USER-X", tmp_path)
    assert accept(user_x, invite(owner, cid, user_x.email, "USER")).status_code == 302
    web = http(user_x)
    assert web.get(f"/c/{cid}/").status_code == 200
    assert sessions_of(user_x)
    account(user_x, "deactivate")
    assert is_active(user_x) is False
    assert sessions_of(user_x) == []
    resp = web.get(f"/c/{cid}/")
    assert resp.status_code == 302 and "/accounts/login/" in resp["Location"]
    assert Client().login(username=user_x.email, password=user_x.plain_password) is False
    assert http(owner).post(f"/c/{cid}/members/{membership_id(cid, user_x)}/", {"action": "REVOKE"}).status_code == 302
    account(user_x, "reactivate")
    assert is_active(user_x) is True
    c = Client()
    assert c.login(username=user_x.email, password=user_x.plain_password) is True
    assert c.get(f"/c/{cid}/").status_code == 404  # the revoked membership stays revoked
    assert operator_actions(user_x) == ["ACCOUNT_DEACTIVATED", "ACCOUNT_REACTIVATED"]


@pytest.mark.tid("T01-27")
def test_account_command_input_errors(fx, tmp_path):
    with pytest.raises(CommandError, match="E-USER-NOT-FOUND"):
        call_command("tfai_account", email=synth_email("nobody"), deactivate=True)
    with pytest.raises(CommandError):
        call_command("tfai_account", email=synth_email("nobody"))  # exactly one of --deactivate/--reactivate
    with psycopg.connect(app_dsn()) as conn:  # runtime role cannot toggle accounts
        with pytest.raises(psycopg.errors.InsufficientPrivilege):
            conn.execute("SELECT tfai_op_set_account_active(1, false)")


# ---------------------------------------------------------------- C-02 token handling (QA-S01-007)
def assert_no_store(resp):
    cc = {p.strip() for p in resp.get("Cache-Control", "").split(",")}
    assert "no-store" in cc, resp.get("Cache-Control")
    assert resp.get("Pragma") == "no-cache"


@pytest.mark.tid("T01-25")
def test_token_bearing_responses_are_no_store_and_token_never_in_url_or_log(fx, tmp_path, caplog):
    import logging

    caplog.set_level(logging.DEBUG)
    u = fx["u"]
    invitee = make_user("TOK-INV", tmp_path)
    owner2 = make_user("TOK-OWN", tmp_path)
    cpa = http(u["CPA-AB"])
    form = cpa.get("/companies/new/")
    assert_no_store(form)
    created = cpa.post("/companies/new/", {"legal_name": "CO-TOKEN Synthetic", "mode": "CPA_CLIENT",
                                          "owner_email": owner2.email})
    assert created.status_code == 200
    assert_no_store(created)
    first_token = TOKEN_RE.search(created.content.decode()).group(1)
    a_cid = create_self(u["OWNER-B"], "CO-TOKEN-B Synthetic")
    invited = http(u["OWNER-B"]).post(f"/c/{a_cid}/invitations/", {"email": invitee.email, "role": "USER"})
    assert_no_store(invited)
    token = TOKEN_RE.search(invited.content.decode()).group(1)
    for body in (created.content.decode(), invited.content.decode()):
        hrefs = re.findall(r'(?:href|action|src)="([^"]*)"', body)
        assert hrefs and not any(t in h for h in hrefs for t in (token, first_token))
    accept_page = http(invitee).get("/invitations/accept/")
    assert_no_store(accept_page)
    assert re.search(r'<form method="post">', accept_page.content.decode())
    # A token offered in the query string is ignored: not echoed, not consumed.
    via_url = http(invitee).get("/invitations/accept/", {"token": token})
    assert via_url.status_code == 200 and token not in via_url.content.decode()
    assert super_sql("SELECT count(*) FROM tfai_invitation WHERE company_id = %s AND consumed_at IS NOT NULL",
                     [a_cid])[0][0] == 0
    done = http(invitee).post("/invitations/accept/", {"token": token})
    assert done.status_code == 302 and token not in done["Location"]
    logged = "\n".join(r.getMessage() + " " + str(r.args) for r in caplog.records)
    assert token not in logged and first_token not in logged
    audit_text = super_sql("SELECT coalesce(string_agg(subject_ref || detail::text, ' '), '') FROM tfai_audit_event")[0][0]
    assert token not in audit_text and first_token not in audit_text
