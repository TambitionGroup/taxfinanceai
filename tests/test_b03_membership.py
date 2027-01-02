"""B-03: company creation, membership as the company-access binding, last-Owner protection.

FSD 1.0 FU-35 (D-04, WP-00): one user, one role. Client-company creation, invitations, acceptance and membership
changes were removed (their R0 tests T01-07.1, T01-08.1, T01-09, T01-10, T01-11, T01-18, T01-20 races and T01-25 are
retired; the negative tests of the removal are in test_wp00_single_user.py). Entitlements come from the Operator CLI
and companies from the product path; the further synthetic accounts and their OWNER memberships are written by the
harness (tests/fixtures.py).
"""
import re
import uuid

import psycopg
import pytest
from django.core.management import call_command
from django.core.management.base import CommandError
from django.test import Client

from tenancy import authority
from tenancy.context import TenantContext
from tenancy.models import AuditEvent

from .conftest import app_dsn, migrator_dsn, super_sql, synth_email
from .fixtures import add_member, app_tx, make_user, scalar

FAKE_HASH = "0" * 64


# ---------------------------------------------------------------- helpers
def http(user):
    c = Client()
    c.force_login(user)
    return c


def grant(user, kind):
    call_command("tfai_entitlement", email=user.email, grant=kind)


def create_self(user, name):
    resp = http(user).post("/companies/new/", {"legal_name": name})
    assert resp.status_code == 302, resp.content
    return uuid.UUID(resp["Location"].strip("/").split("/")[-1])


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
    a = create_self(u["OWNER-A"], "CO-A Synthetic Ltd")
    b = create_self(u["OWNER-B"], "CO-B Synthetic Inc")
    for cid, members in ((a, ("USER-A", "CPA-AB")), (b, ("USER-B", "CPA-AB"))):
        for label in members:
            add_member(cid, u[label])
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
                     "tfai_offboarding", "tfai_custody_event",  # B-20
                     "tfai_settings_version", "tfai_company_key", "tfai_settings_stale",  # WP-01 settings
                     "tfai_cpa_authorization", "tfai_settings_rendition",  # WP-01 SET-013, OPS-014
                     "tfai_agent_binding", "tfai_drive_root_request", "tfai_intake_request", "tfai_intake_item",
                     "tfai_intake_receipt", "tfai_intake_report", "tfai_native_export_receipt",
                     "tfai_native_source", "tfai_source_derived",  # WP-02 FU-1, FU-2
                     "tfai_extraction_record", "tfai_extracted_value",  # WP-03 FU-3
                     "tfai_second_reading",  # OD-109
                     "tfai_dependency", "tfai_dep_consumer",  # WP-03 FU-15
                     "tfai_exception_threshold", "tfai_exception_disposition",  # WP-03 FU-21
                     "tfai_figure_trace", "tfai_figure_trace_link", "tfai_figure_attestation",  # WP-03 FU-32
                     "tfai_derivation", "tfai_container", "tfai_parse_request", "tfai_parse_cell",  # WP-03 FU-3 formats
                     "tfai_fiscal_period", "tfai_intake_run", "tfai_expected_mark",
                     "tfai_company_knowledge", "tfai_ledger_report", "tfai_ledger_report_line",
                     "tfai_reference_document", "tfai_reference_link", "tfai_opening_baseline",
                     "tfai_year_status", "tfai_user_decision",  # WP-04 FU-5, FU-16, FU-20; R1B-REV-012
                     "tfai_drive_folder", "tfai_output", "tfai_requirement", "tfai_event_log",  # WP-12 FU-36 to FU-39
                     # WP-14 FU-40 to FU-46
                     "tfai_employee", "tfai_employee_version", "tfai_payroll_setting", "tfai_payroll_pack_use",
                     "tfai_pay_period", "tfai_timesheet", "tfai_timesheet_reading", "tfai_pay_amount", "tfai_pay_opening",
                     "tfai_pay_line", "tfai_payroll_payment", "tfai_payroll_proposal",
                     # WP-13 FU-47 to FU-50
                     "tfai_customer_invoice", "tfai_invoice_setting", "tfai_invoice_answer", "tfai_invoice_run",
                     "tfai_cost_setting", "tfai_mileage_report",  # WP-17 FU-51 to FU-54
                     "tfai_gst_method", "tfai_gst_return", "tfai_gst_event",  # WP-18 FU-55 to FU-59
                     "tfai_deadline", "tfai_deadline_change", "tfai_calendar_setting", "tfai_todo_section", "tfai_todo_link", "tfai_todo_odd", "tfai_todo_state",  # WP-11 FU-60 to FU-63
                     "tfai_register_entry",  # WP-15 FU-64
                     "tfai_cpa_package",  # WP-16 FU-78
                     "tfai_work_task", "tfai_work_checkpoint", "tfai_work_object", "tfai_work_operation", "tfai_work_call", "tfai_skill_test",  # WP-07 FU-6, FU-22
                     "tfai_recon_rules", "tfai_class_rules", "tfai_line_class",
                        "tfai_line_fx", "tfai_recon_run", "tfai_recon_item", "tfai_recon_member", "tfai_recon_decision",  # WP-05 FU-17
                     "tfai_supplier_document", "tfai_supplier_doc_class", "tfai_supplier_doc_proposal",  # WP-05 FU-19
                     "tfai_ledger_detail_line", "tfai_ledger_aging_line", "tfai_coa_line", "tfai_coa_gifi", "tfai_cpa_none",
                     "tfai_ledger_compare", "tfai_ledger_difference",  # WP-06 FU-18
                     "tfai_ledger_change_request", "tfai_ledger_change_state",
                     "tfai_cpa_adjustment", "tfai_cpa_adjustment_state",
                     "tfai_client", "tfai_client_copy", "tfai_client_delivery", "tfai_client_mail", "tfai_client_share", "tfai_client_todo", "tfai_client_use",
                     "tfai_inbox_file", "tfai_invoice_mark", "tfai_ledger_mark", "tfai_push_device", "tfai_year_check",
                     "tfai_inbox_folder", "tfai_office_area", "tfai_year_lock", "tfai_mail_message", "tfai_mail_box",  # TFAI-DEC-R1C-001
                     # step 3 of the next version (banking 0049, 0050, 0052); the installation, its administrator and the CPA accounts belong to no company and are closed in the same way
                     "tfai_book", "tfai_chart_account", "tfai_chart_account_version", "tfai_account_match", "tfai_entry", "tfai_entry_line", "tfai_entry_source",
                     "tfai_payment_link", "tfai_txn_line_version", "tfai_line_confirmation", "tfai_line_confirmation_item", "tfai_adjustment_place", "tfai_year_review",
                     "tfai_installation", "tfai_administrator", "tfai_company_holder", "tfai_holder_offer", "tfai_cpa_account", "tfai_account_suspension",
                     "tfai_platform_access", "tfai_platform_view",
                     # step 4 (banking 0053, 0054): the exchange rates, the review and the numbers of the invoices, K3 definer functions only
                     "tfai_fx_request", "tfai_fx_rate", "tfai_fx_own", "tfai_fx_change", "tfai_invoice_review", "tfai_invoice_series", "tfai_invoice_number", "tfai_copy_name",
                     "tfai_wave_report", "tfai_early_row", "tfai_line_note",  # banking 0055, 0056: the reports of Wave, the notes on bank lines
                     "tfai_system_file", "tfai_timesheet_paper", "tfai_wage_outside", "tfai_cost_item",  # banking 0057: timesheets, pay slips, entered costs
                     "tfai_source_out", "tfai_inbox_check", "tfai_inbox_change", "tfai_copy_move",  # banking 0058: changes of the Inbox
                     "tfai_account_number", "tfai_cra_notice",  # banking 0059: numbers of an account, notices of the CRA
                     "tfai_rec_run", "tfai_rec_answer",  # banking 0063: the reconciliation of a year
                     "tfai_paper_event", "tfai_cpa_firm", "tfai_letter_text", "tfai_tax_reason",  # banking 0064: the CPA papers and the T2 draft
                     "tfai_platform_setting", "tfai_account_limit", "tfai_platform_drive", "tfai_store", "tfai_store_folder", "tfai_store_file", "tfai_upload", "tfai_store_ticket", "tfai_store_trash", "tfai_store_copy", "tfai_release_result",
                     "tfai_terms", "tfai_terms_acceptance", "tfai_account_self", "tfai_registration", "tfai_message", "tfai_message_seen", "tfai_leave", "tfai_cpa_wanted", "tfai_company_document",
                     "tfai_ai_price", "tfai_ai_allowance", "tfai_ai_key", "tfai_ai_run", "tfai_ai_call", "tfai_ai_notice", "tfai_ai_bill", "tfai_ai_look",  # banking 0067: the Drive of the platform
                     "tfai_invoice_press", "tfai_line_no_invoice", "tfai_mail_connection", "tfai_outlook_look", "tfai_trade_record", "tfai_trade_version", "tfai_trade_file", "tfai_trade_logo", "tfai_sale_document", "tfai_sale_version", "tfai_sale_event", "tfai_payment", "tfai_bill", "tfai_booking", "tfai_booking_proposal", "tfai_statement_file", "tfai_line_number", "tfai_security_trade", "tfai_security_holding", "tfai_book_act", "tfai_change_over", "tfai_dividend_plan", "tfai_pack_text"}  # banking 0068: bookkeeping and invoicing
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
                "tfai_call_entry", "tfai_call_verified",  # REV-023: written and read only by the SECURITY DEFINER channel entry steps
                "tfai_channel_key", "tfai_channel_nonce",  # REV-024: the MCP grant-proof key and used nonces
                "tfai_phase1_waiver",  # DEV-06H H-03: instance-level, Operator only
                "tfai_t2_output_kind",  # WP-00 FU-24: global registry of T2-related output kinds, migrations only
                "tfai_field_rule",  # WP-01 FU-27: the field rule file (public design data), migrations only
                "tfai_agent",  # WP-09a: the backup agent registry, Operator and backup functions only (no app grant)
                "tfai_agent_secret", "tfai_agent_nonce",  # WP-09a FU-1: agent keys and used nonces, definer functions only
                "tfai_reset_request", "tfai_reset_log",  # WP-09a FU-33: reset requests and their log, definer functions only
                "tfai_daily_log_queue",  # WP-09a FU-33 step 7: the reset log's Daily Log entries, definer functions only
                "tfai_parser",  # WP-03 FU-3: the deterministic parser registry (public code hashes), migrations only
                "tfai_exception_floor",  # WP-03 FU-21: the product risk floors per check code, migrations only
                "tfai_user_decision_tool"}  # R1B-REV-012: the user-reserved tools and their subjects, migrations only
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
        owners = conn.execute("SELECT user_id, identity_assurance FROM tfai_membership "
                              "WHERE identity_assurance = 'COMPANY_CREATOR'").fetchall()
        assert owners == [(u.pk, "COMPANY_CREATOR")]
        assert {r[0] for r in conn.execute("SELECT role FROM tfai_membership")} == {"OWNER"}  # FU-35
        assert scalar(conn, "SELECT count(*) FROM tfai_audit_event WHERE action = 'COMPANY_CREATED'") == 1


@pytest.mark.tid("T01-16")
def test_creation_requires_installation_entitlement(fx):
    u = fx["u"]
    for label in ("NOENT", "USER-A", "CPA-AB"):
        resp = http(u[label]).post("/companies/new/", {"legal_name": "Denied Co"})
        assert resp.status_code == 403 and error_code(resp) == "E-AUTH-ENTITLEMENT"
    # Owner of a company without the entitlement cannot create another one.
    resp = http(u["OWNER-A2"]).post("/companies/new/", {"legal_name": "X"})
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
    with app_tx(user=fx["u"]["OWNER-A"]) as conn:  # own entitlements only
        assert conn.execute("SELECT kind FROM tfai_entitlement").fetchall() == [("COMPANY_CREATE",)]


# ---------------------------------------------------------------- T01-13 roles (FU-35; TFAI-DEC-R1C-001: CLIENT; TFAI-DEC-NEXT-002: CPA)
@pytest.mark.tid("T01-13")
@pytest.mark.parametrize("bad_role", ["USER", "STAFF", "REVIEWER", "AUDITOR", "owner", "cpa", ""])
def test_role_check_constraint_accepts_only_owner_even_for_superuser(fx, bad_role):
    with pytest.raises(psycopg.errors.CheckViolation):
        super_sql("UPDATE tfai_membership SET role = %s WHERE company_id = %s", [bad_role, fx["A"]])
    with pytest.raises(psycopg.errors.CheckViolation):
        super_sql("INSERT INTO tfai_membership (company_id, user_id, role, status, identity_assurance) "
                  "VALUES (%s, %s, %s, 'ACTIVE', 'COMPANY_CREATOR')", [fx["A"], fx["u"]["OUTSIDER"].pk, bad_role])
    assert super_sql("SELECT DISTINCT role FROM tfai_membership") == [("OWNER",)]


# ---------------------------------------------------------------- T01-19 unauthorized function calls
@pytest.mark.tid("T01-19")
def test_unauthorized_function_calls(fx):
    a = fx["A"]
    with pytest.raises(psycopg.Error) as e:
        db_call(None, None, "SELECT tfai_create_company(%s)", ["Anon Co"])
    assert code_of(e) == "E-AUTH-REQUIRED"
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
def test_revoked_member_cannot_act(fx, tmp_path):
    """A revoked membership (an R0 history row; test-only revocation) gives no access, even with a forged context."""
    u = fx["u"]
    cid = create_self(u["OWNER-B"], "CO-R Synthetic")
    add_member(cid, u["OWNER-A2"])
    super_sql("UPDATE tfai_membership SET status = 'REVOKED', revoked_at = now() WHERE company_id = %s AND user_id = %s",
              [cid, u["OWNER-A2"].pk])
    with app_tx(user=u["OWNER-A2"], company=cid) as conn:
        assert scalar(conn, "SELECT public.tfai_ctx_company_id()") is None
        assert scalar(conn, "SELECT count(*) FROM tfai_company") == 0
    assert http(u["OWNER-A2"]).get(f"/c/{cid}/").status_code == 404
    assert active_owners(cid) == 1


# ---------------------------------------------------------------- T01-20 last-Owner backstop
@pytest.mark.tid("T01-20")
def test_backstop_rejects_ownerless_active_company_at_commit(fx):
    u = fx["u"]
    cid = create_self(u["OWNER-B"], "CO-RACE-3")
    add_member(cid, u["OWNER-A2"])
    with pytest.raises(psycopg.Error, match="E-AUTH-LAST-OWNER"):
        super_sql("UPDATE tfai_membership SET status = 'REVOKED' WHERE company_id = %s", [cid])
    assert active_owners(cid) == 2


# ---------------------------------------------------------------- T01-21 pending workspace guard
@pytest.mark.tid("T01-21")
def test_pending_workspace_is_draft_preparation_only():
    """OWNER_PENDING exists only in R0 history (FU-35 activates such companies); the guard itself stays."""
    A = authority.Action
    t = tenant("OWNER", "OWNER_PENDING")
    for action in (A.CONFIRM_PROPOSAL, A.ACTIVATE_SKILL, A.RECORD_POSTING_ATTESTATION, A.RELEASE_QUARANTINE,
                   A.RECORD_INVOICE_SEND, A.FULL_EXPORT, A.MANAGE_MEMBERSHIP, A.MANAGE_SETTINGS,
                   A.RUN_ACTIVE_SKILL, A.RECORD_CPA_CONCLUSION):
        assert not authority.allowed(t, action), action
    for action in (A.IMPORT_SOURCES, A.EDIT_DRAFT, A.DRAFT_EXPORT):
        assert authority.allowed(t, action), action
    for role in ("USER", "CLIENT"):  # a former role is never allowed anything; what a client may do is a property of each tool
        assert not any(authority.allowed(tenant(role), a) for a in A)
    assert all(authority.allowed(tenant("CPA"), a) for a in A)  # TFAI-DEC-NEXT-002: what is beyond the role is asked per tool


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
    resp = http(u).post("/companies/new/", {"legal_name": "Second"})
    assert error_code(resp) == "E-AUTH-ENTITLEMENT"
    ops = AuditEvent.objects.using("operator").filter(actor_kind="OPERATOR", subject_ref=f"user:{u.pk}")
    assert sorted(ops.values_list("action", flat=True)) == ["ENTITLEMENT_GRANTED", "ENTITLEMENT_REVOKED"]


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
        add_member(cid, o)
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
    cid, owner, (user_x,) = owner_company(tmp_path, "OWNER-X", ("USER-X",))
    web = http(user_x)
    assert web.get(f"/c/{cid}/").status_code == 200
    assert sessions_of(user_x)
    account(user_x, "deactivate")
    assert is_active(user_x) is False
    assert sessions_of(user_x) == []
    resp = web.get(f"/c/{cid}/")
    assert resp.status_code == 302 and "/accounts/login/" in resp["Location"]
    assert Client().login(username=user_x.email, password=user_x.plain_password) is False
    super_sql("UPDATE tfai_membership SET status = 'REVOKED', revoked_at = now() WHERE company_id = %s AND user_id = %s",
              [cid, user_x.pk])  # test-only: an R0 revocation (no product path since FU-35)
    # WP00-REV-001 (FU-35): this shared harness database holds other active accounts, so the Operator's reactivation
    # is refused with nothing changed (tests/test_wp00_single_user.py tests it on an installation of one user)
    with pytest.raises(CommandError, match="E-SECOND-USER"):
        account(user_x, "reactivate")
    assert is_active(user_x) is False
    super_sql("UPDATE auth_user SET is_active = true WHERE id = %s", [user_x.pk])  # harness only: an R0 reactivation
    assert is_active(user_x) is True
    c = Client()
    assert c.login(username=user_x.email, password=user_x.plain_password) is True
    assert c.get(f"/c/{cid}/").status_code == 404  # the revoked membership stays revoked
    assert operator_actions(user_x) == ["ACCOUNT_DEACTIVATED"]


@pytest.mark.tid("T01-27")
def test_account_command_input_errors(fx, tmp_path):
    with pytest.raises(CommandError, match="E-USER-NOT-FOUND"):
        call_command("tfai_account", email=synth_email("nobody"), deactivate=True)
    with pytest.raises(CommandError):
        call_command("tfai_account", email=synth_email("nobody"))  # exactly one of --deactivate/--reactivate
    with psycopg.connect(app_dsn()) as conn:  # runtime role cannot toggle accounts
        with pytest.raises(psycopg.errors.InsufficientPrivilege):
            conn.execute("SELECT tfai_op_set_account_active(1, false)")


# ---------------------------------------------------------------- C-02 no-store (QA-S01-007)
def assert_no_store(resp):
    cc = {p.strip() for p in resp.get("Cache-Control", "").split(",")}
    assert "no-store" in cc, resp.get("Cache-Control")
    assert resp.get("Pragma") == "no-cache"


@pytest.mark.tid("T01-25")
def test_company_form_is_no_store(fx):
    """T01-25 covered the invitation tokens, which no longer exist (FU-35); the company form keeps no-store."""
    assert_no_store(http(fx["u"]["OWNER-A"]).get("/companies/new/"))
