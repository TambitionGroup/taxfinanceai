"""B-02: tenant isolation on PostgreSQL 17 (T01-01..T01-06, T01-22).

FX-M01 subset: CO-A, CO-B; OWNER-A, USER-A, CPA-AB (A and B), USER-B, OWNER-B, USER-X.
"""
import re
import uuid

import psycopg
import pytest
from django.db import connection
from django.test import Client

from tenancy.models import AuditEvent, Company, Membership

from .fixtures import app_tx, make_user, scalar, super_company, super_membership, super_sql

TENANT_TABLES = ("tfai_company", "tfai_membership", "tfai_audit_event")
OPERATOR_ONLY_TABLES = {"tfai_drive_root",  # H-2 §2.2: never readable by the runtime
                        # WP-02 FU-1/FU-2: read and written only by the intake tools' definer functions
                        "tfai_agent_binding", "tfai_drive_root_request", "tfai_intake_request", "tfai_intake_item",
                        "tfai_intake_receipt", "tfai_intake_report", "tfai_native_export_receipt",
                        "tfai_native_source", "tfai_source_derived",
                        # WP-03 FU-3: read and written only by the extraction tools' definer functions
                        "tfai_extraction_record", "tfai_extracted_value", "tfai_second_reading",
                        # WP-03 FU-15: the dependency graph, written and read only by K3 definer functions
                        "tfai_dependency", "tfai_dep_consumer",
                        # WP-03 FU-21: exception thresholds and dispositions, written only by K3 definer functions
                        "tfai_exception_threshold", "tfai_exception_disposition",
                        # WP-03 FU-32: the figure trace store, written and read only by K3 definer functions
                        "tfai_figure_trace", "tfai_figure_trace_link", "tfai_figure_attestation",
                        # WP-03 FU-3 formats: derivations, containers and the full-bytes path, K3 definer functions only
                        "tfai_derivation", "tfai_container", "tfai_parse_request", "tfai_parse_cell",
                        # WP-04 FU-5: fiscal periods, derived and read only by K3 definer functions
                        "tfai_fiscal_period", "tfai_intake_run", "tfai_expected_mark",
                        "tfai_company_knowledge", "tfai_ledger_report", "tfai_ledger_report_line",
                        "tfai_reference_document", "tfai_reference_link", "tfai_opening_baseline",
                        "tfai_year_status",
                        # WP-05 FU-17: reconciliation rules, K3 definer functions only
                        "tfai_recon_rules", "tfai_class_rules", "tfai_line_class",
                        "tfai_line_fx", "tfai_recon_run", "tfai_recon_item", "tfai_recon_member", "tfai_recon_decision",
                        # WP-05 FU-19: supplier documents, K3 definer functions only
                        "tfai_supplier_document", "tfai_supplier_doc_class", "tfai_supplier_doc_proposal",
                        "tfai_ledger_detail_line", "tfai_ledger_aging_line", "tfai_coa_line", "tfai_coa_gifi", "tfai_cpa_none",
                        "tfai_ledger_compare", "tfai_ledger_difference",
                        "tfai_ledger_change_request", "tfai_ledger_change_state",
                        "tfai_cpa_adjustment", "tfai_cpa_adjustment_state",
                        "tfai_user_decision",  # R1B-REV-012
                        # WP-12 FU-36 to FU-39: files into Drive, requirements and the event log, K3 definer functions only
                        "tfai_drive_folder", "tfai_output", "tfai_requirement", "tfai_event_log",
                        # WP-14 FU-40 to FU-46: payroll, K3 definer functions only
                        "tfai_employee", "tfai_employee_version", "tfai_payroll_setting", "tfai_payroll_pack_use",
                        "tfai_pay_period", "tfai_timesheet", "tfai_timesheet_reading", "tfai_pay_amount", "tfai_pay_opening",
                        "tfai_pay_line", "tfai_payroll_payment", "tfai_payroll_proposal",
                        # WP-13 FU-47 to FU-50: the invoice check, K3 definer functions only
                        "tfai_customer_invoice", "tfai_invoice_setting", "tfai_invoice_answer", "tfai_invoice_run",
                        # WP-17 FU-51 to FU-54: home, vehicle and mileage, K3 definer functions only
                        "tfai_cost_setting", "tfai_mileage_report",
                        # WP-18 FU-55 to FU-59: GST/HST, K3 definer functions only
                        "tfai_gst_method", "tfai_gst_return", "tfai_gst_event",
                        # WP-11 FU-60 to FU-63: the tax calendar and its Todoist tasks, K3 definer functions only
                        "tfai_deadline", "tfai_deadline_change", "tfai_calendar_setting", "tfai_todo_section", "tfai_todo_link", "tfai_todo_odd",
                        "tfai_register_entry",  # WP-15 FU-64: the registers, K3 definer functions only
                        "tfai_cpa_package",  # WP-16 FU-78: the orders of a CPA package, K3 definer functions only
                        "tfai_work_task", "tfai_work_checkpoint", "tfai_work_object", "tfai_work_operation", "tfai_work_call", "tfai_skill_test",  # WP-07 FU-6, FU-22: work tasks, K3 definer functions only
                        # TFAI-DEC-R1C-001: the client and what is made for the client, K3 definer functions only
                        "tfai_client", "tfai_client_copy", "tfai_client_delivery", "tfai_client_mail", "tfai_client_share", "tfai_client_todo", "tfai_client_use",
                        "tfai_inbox_file", "tfai_invoice_mark", "tfai_ledger_mark", "tfai_push_device", "tfai_year_check",
                        "tfai_inbox_folder", "tfai_office_area", "tfai_year_lock", "tfai_mail_message", "tfai_mail_box",
                        "tfai_todo_state",  # the last run of the sync, one row of the installation
                        # step 3 of the next version (banking 0049, 0050, 0052): K3 definer functions only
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


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_b02")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "CPA-AB", "USER-B", "OWNER-B", "USER-X")}
    a = super_company("CO-A Synthetic Ltd", u["OWNER-A"])
    b = super_company("CO-B Synthetic Inc", u["OWNER-B"])
    super_membership(a, u["USER-A"], "USER")
    super_membership(a, u["CPA-AB"], "CPA")
    super_membership(b, u["USER-B"], "USER")
    super_membership(b, u["CPA-AB"], "CPA")
    # Company-scoped audit rows so tenant-specific reads are non-trivial.
    for cid, owner in ((a, u["OWNER-A"]), (b, u["OWNER-B"])):
        super_sql(
            "INSERT INTO tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref) "
            "VALUES (%s, %s, 'SYSTEM', 'FIXTURE', 'fixture')",
            [cid, owner.pk],
        )
    return {"u": u, "A": a, "B": b}


def login(user):
    c = Client()
    c.force_login(user)
    return c


@pytest.mark.tid("T01-01")
def test_cpa_sees_each_company_separately_via_http(fx):
    c = login(fx["u"]["CPA-AB"])
    ra = c.get(f"/c/{fx['A']}/")
    rb = c.get(f"/c/{fx['B']}/")
    assert ra.status_code == rb.status_code == 200
    a_html, b_html = ra.content.decode(), rb.content.decode()
    assert "CO-A Synthetic Ltd" in a_html and "CO-B Synthetic Inc" not in a_html
    assert "CO-B Synthetic Inc" in b_html and "CO-A Synthetic Ltd" not in b_html
    # WP-00 (FU-35): the company page no longer lists members; no identifier of the other company leaks.
    assert str(fx["B"]) not in a_html and str(fx["A"]) not in b_html
    # Switching requires explicit selection: the switcher lists both, opens neither.
    sw = c.get("/companies/").content.decode()
    assert "CO-A Synthetic Ltd" in sw and "CO-B Synthetic Inc" in sw


@pytest.mark.tid("T01-01")
def test_cpa_db_context_returns_only_selected_company_rows(fx):
    cpa = fx["u"]["CPA-AB"]
    for own, other in ((fx["A"], fx["B"]), (fx["B"], fx["A"])):
        with app_tx(user=cpa, company=own) as conn:
            for table, col in (("tfai_company", "id"), ("tfai_membership", "company_id"), ("tfai_audit_event", "company_id")):
                rows = conn.execute(f"SELECT DISTINCT {col} FROM {table}").fetchall()
                assert rows == [(own,)], (table, rows)
                assert scalar(conn, f"SELECT count(*) FROM {table} WHERE {col} = %s", [other]) == 0


@pytest.mark.tid("T01-02.1")
def test_forged_company_id_is_404_without_existence_signal_and_audited(fx):
    c = login(fx["u"]["USER-B"])
    real = c.get(f"/c/{fx['A']}/")
    absent = c.get(f"/c/{uuid.uuid4()}/")
    assert real.status_code == absent.status_code == 404
    strip = lambda b: re.sub(rb'name="csrfmiddlewaretoken" value="[^"]+"', b"CSRF", b)  # per-request token
    assert strip(real.content) == strip(absent.content)
    assert b"CO-A" not in real.content
    denies = AuditEvent.objects.using("operator").filter(
        action="DENY_COMPANY_ACCESS", actor_user_id=fx["u"]["USER-B"].pk, subject_ref=f"company:{fx['A']}"
    )
    assert denies.count() == 1
    assert denies.get().company_id is None


@pytest.mark.tid("T01-03.1")
def test_runtime_session_cannot_reach_other_company(fx):
    with app_tx(user=fx["u"]["USER-B"], company=fx["B"]) as conn:
        assert scalar(conn, "SELECT count(*) FROM tfai_company WHERE id = %s", [fx["A"]]) == 0
        assert scalar(conn, "SELECT count(*) FROM tfai_membership WHERE company_id = %s", [fx["A"]]) == 0
        joined = conn.execute(
            "SELECT DISTINCT c.id FROM tfai_company c JOIN tfai_membership m ON m.company_id = c.id"
        ).fetchall()
        assert joined == [(fx["B"],)]
        cross = conn.execute(
            "SELECT count(*) FROM tfai_company c CROSS JOIN tfai_audit_event e WHERE c.id <> e.company_id"
        ).fetchone()[0]
        assert cross == 0
    # Write referencing CO-A parent from a CO-B context is refused (RLS WITH CHECK).
    with pytest.raises(psycopg.errors.InsufficientPrivilege, match="row-level security"):
        with app_tx(user=fx["u"]["USER-B"], company=fx["B"]) as conn:
            conn.execute(
                "INSERT INTO tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref) "
                "VALUES (%s, %s, 'USER', 'X', 'x')",
                [fx["A"], fx["u"]["USER-B"].pk],
            )


@pytest.mark.tid("T01-04")
def test_no_context_returns_zero_rows_in_every_rls_table(fx):
    with app_tx() as conn:
        tables = [r[0] for r in conn.execute(
            "SELECT c.relname FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace "
            "WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relrowsecurity ORDER BY 1"
        )]
        assert set(TENANT_TABLES) <= set(tables)
        for t in tables:
            if not scalar(conn, "SELECT has_any_column_privilege(%s, 'SELECT')", [f"public.{t}"]):
                assert t in OPERATOR_ONLY_TABLES, t  # no runtime read at all (H-2 §2.2 root registry)
                continue
            assert scalar(conn, f"SELECT count(*) FROM {t}") == 0, t


@pytest.mark.tid("T01-04")
def test_user_only_context_is_own_membership_bootstrap_not_tenant_data(fx):
    cpa = fx["u"]["CPA-AB"]
    with app_tx(user=cpa) as conn:
        assert sorted(r[0] for r in conn.execute("SELECT company_id FROM tfai_membership")) == sorted([fx["A"], fx["B"]])
        assert {r[0] for r in conn.execute("SELECT user_id FROM tfai_membership")} == {cpa.pk}
        assert scalar(conn, "SELECT count(*) FROM tfai_company") == 2
        assert scalar(conn, "SELECT count(*) FROM tfai_audit_event") == 0  # tenant-specific: needs company context


@pytest.mark.tid("T01-05")
def test_pooled_connection_never_carries_context(fx):
    c = login(fx["u"]["CPA-AB"])
    pids = set()

    def after_request_state():
        with connection.cursor() as cur:
            cur.execute(
                "SELECT pg_backend_pid(), coalesce(current_setting('app.user_id', true), ''),"
                " coalesce(current_setting('app.company_id', true), ''),"
                " (SELECT count(*) FROM tfai_company), (SELECT count(*) FROM tfai_membership)"
            )
            pid, uid, cid, n_company, n_member = cur.fetchone()
        pids.add(pid)
        assert (uid, cid, n_company, n_member) == ("", "", 0, 0)

    assert c.get(f"/c/{fx['A']}/").status_code == 200
    after_request_state()
    assert c.get(f"/c/{fx['B']}/").status_code == 200
    after_request_state()
    anon = Client()
    resp = anon.get(f"/c/{fx['A']}/")
    assert resp.status_code == 302 and "/accounts/login/" in resp["Location"]
    after_request_state()
    assert len(pids) == 1, "test must exercise one persistent connection"
    assert connection.settings_dict["CONN_MAX_AGE"] > 0


@pytest.mark.tid("T01-05")
def test_orm_outside_request_sees_nothing(fx):
    assert Company.objects.count() == 0
    assert Membership.objects.count() == 0


@pytest.mark.tid("T01-22")
@pytest.mark.parametrize(
    "raw_user,raw_company",
    [
        ("abc", None),
        ("1 OR 1=1", None),
        ("", ""),
        ("-1", None),
        (None, "not-a-uuid"),
        (None, "00000000-0000-0000-0000-000000000000"),
        ("99999999999999999999999", "x'; DROP TABLE tfai_company; --"),
    ],
)
def test_malformed_context_denies_without_error(fx, raw_user, raw_company):
    with app_tx(raw_user=raw_user, raw_company=raw_company) as conn:
        for t in TENANT_TABLES:
            assert scalar(conn, f"SELECT count(*) FROM {t}") == 0


@pytest.mark.tid("T01-22")
def test_forged_company_context_for_non_member_denies(fx):
    # USER-B forges app.company_id = CO-A at the database layer (bypassing middleware).
    with app_tx(user=fx["u"]["USER-B"], company=fx["A"]) as conn:
        for t in TENANT_TABLES:
            col = "id" if t == "tfai_company" else "company_id"
            assert scalar(conn, f"SELECT count(*) FROM {t} WHERE {col} = %s", [fx["A"]]) == 0
        assert scalar(conn, "SELECT public.tfai_ctx_company_id()") is None


@pytest.mark.tid("T01-15")
def test_runtime_cannot_write_tenancy_tables_or_alter_audit(fx):
    stmts = [
        ("INSERT INTO tfai_company (id, legal_name, workspace_state, created_by_id) VALUES (gen_random_uuid(), 'x', 'ACTIVE', %s)", [fx["u"]["USER-A"].pk]),
        ("UPDATE tfai_company SET legal_name = 'x'", None),
        ("DELETE FROM tfai_company", None),
        ("INSERT INTO tfai_membership (company_id, user_id, role, status, identity_assurance) VALUES (%s, %s, 'OWNER', 'ACTIVE', 'COMPANY_CREATOR')", [fx["A"], fx["u"]["USER-A"].pk]),
        ("UPDATE tfai_membership SET role = 'OWNER'", None),
        ("DELETE FROM tfai_membership", None),
        ("UPDATE tfai_audit_event SET action = 'x'", None),
        ("DELETE FROM tfai_audit_event", None),
        ("TRUNCATE tfai_audit_event", None),
    ]
    for sql, params in stmts:
        with pytest.raises(psycopg.errors.InsufficientPrivilege):
            with app_tx(user=fx["u"]["OWNER-A"], company=fx["A"]) as conn:
                conn.execute(sql, params)


@pytest.mark.tid("T01-15")
def test_audit_append_only_even_for_superuser(fx):
    with pytest.raises(psycopg.Error, match="E-AUDIT-APPEND-ONLY"):
        super_sql("UPDATE tfai_audit_event SET action = 'tamper' WHERE action = 'FIXTURE'")
    with pytest.raises(psycopg.Error, match="E-AUDIT-APPEND-ONLY"):
        super_sql("DELETE FROM tfai_audit_event WHERE action = 'FIXTURE'")


@pytest.mark.tid("T01-04")
def test_operator_role_sees_no_tenant_rows(fx):
    assert Company.objects.using("operator").count() == 0
    assert Membership.objects.using("operator").count() == 0
    assert AuditEvent.objects.using("operator").exclude(company=None).count() == 0


# ---------------------------------------------------------------- C-01 inactive account (QA-S01-006)
@pytest.mark.tid("T01-24")
def test_inactive_account_context_is_null_at_db_and_anonymous_over_http(fx, tmp_path):
    """C-01: the database read helpers share the deactivation semantics of the
    write functions; a deactivated account reads nothing, even with a forged
    context, and its prior web session is anonymous."""
    a = fx["A"]
    user_d = make_user("USER-D", tmp_path)
    super_membership(a, user_d, "USER")
    web = login(user_d)
    assert web.get(f"/c/{a}/").status_code == 200
    with app_tx(user=user_d, company=a) as conn:  # active: context resolves
        assert scalar(conn, "SELECT tfai_ctx_user_id()") == user_d.pk
        assert scalar(conn, "SELECT tfai_ctx_company_id()") == a
    super_sql("UPDATE auth_user SET is_active = false WHERE id = %s", [user_d.pk])  # OWNER-A stays an active Owner
    with app_tx(user=user_d, company=a) as conn:
        assert scalar(conn, "SELECT tfai_ctx_user_id()") is None
        assert scalar(conn, "SELECT tfai_ctx_company_id()") is None
        assert scalar(conn, "SELECT tfai_ctx_role()") is None
        for table in TENANT_TABLES + ("tfai_invitation", "tfai_entitlement"):
            assert scalar(conn, f"SELECT count(*) FROM {table}") == 0, table
    with app_tx(user=user_d, company=a) as conn:
        with pytest.raises(psycopg.Error) as e:
            conn.execute("SELECT tfai_create_company(%s)", ["CO-D Synthetic"])  # WP-00: invite_member is retired
        assert e.value.diag.message_primary == "E-AUTH-REQUIRED"
    resp = web.get(f"/c/{a}/")
    assert resp.status_code == 302 and "/accounts/login/" in resp["Location"]


# ---------------------------------------------------------------- C-07 runtime route sweep (QA-S01-005)
NON_COMPANY_ROUTES = {"", "healthz", "accounts/login/", "accounts/logout/", "companies/", "companies/new/"}
# WP-00 (FU-35): "invitations/accept/" is removed


def _routes():
    from django.urls import get_resolver

    out = []
    for p in get_resolver().url_patterns:
        out.append((str(p.pattern), set(p.pattern.converters)))
    return out


def _url(pattern, company_id, membership_id=1):
    """Fill every route parameter: company_id as given, other UUIDs random, integers with membership_id."""
    path = pattern.replace("<uuid:company_id>", str(company_id))
    path = re.sub(r"<uuid:[a-z_]+>", lambda m: str(uuid.uuid4()), path)
    return "/" + re.sub(r"<int:[a-z_]+>", str(membership_id), path)


@pytest.mark.tid("T01-30")
def test_every_company_scoped_route_denies_without_existence_signal(fx, tmp_path):
    from django.db import connection as dj

    u = fx["u"]
    a = fx["A"]
    routes = _routes()
    company_routes = [p for p, conv in routes if "company_id" in conv]
    # Any new route must be classified: either company-scoped (swept here) or reviewed into this allowlist.
    assert {p for p, conv in routes if "company_id" not in conv} == NON_COMPANY_ROUTES
    assert company_routes, "no company-scoped routes found"
    revoked = make_user("REVOKED-A", tmp_path)
    super_membership(a, revoked, "USER")
    super_sql("UPDATE tfai_membership SET status = 'REVOKED', revoked_at = now() WHERE company_id = %s AND user_id = %s",
              [a, revoked.pk])
    inactive = make_user("INACTIVE-A", tmp_path)
    super_membership(a, inactive, "USER")
    web_inactive = login(inactive)
    super_sql("UPDATE auth_user SET is_active = false WHERE id = %s", [inactive.pk])
    forged = uuid.uuid4()
    member = login(u["USER-A"])
    captured = []

    def capture(execute, sql, params, many, context):
        captured.append((sql, params))
        return execute(sql, params, many, context)

    with dj.execute_wrapper(capture):
        for pattern in company_routes:
            for method in ("get", "post"):
                bodies = set()
                for who, client, cid in (("non-member", login(u["USER-B"]), a), ("forged", login(u["USER-B"]), forged),
                                         ("revoked", login(revoked), a)):
                    resp = getattr(client, method)(_url(pattern, cid))
                    assert resp.status_code == 404, (pattern, method, who, resp.status_code)
                    main = re.search(rb"<main>.*</main>", resp.content, re.S).group(0)
                    bodies.add(main.replace(str(cid).encode(), b"<id>"))  # header differs per signed-in user only
                assert len(bodies) == 1, (pattern, method, "404 bodies differ")  # no existence signal
                for who, client in (("inactive", web_inactive), ("anonymous", Client())):
                    resp = getattr(client, method)(_url(pattern, a))
                    assert resp.status_code == 302 and "/accounts/login/" in resp["Location"], (pattern, method, who)
                # Interleave a legitimate member request on the same pooled connection.
                assert member.get(f"/c/{a}/").status_code == 200
    # No context survives a request on the reused connection.
    with dj.cursor() as cur:
        cur.execute("SELECT current_setting('app.user_id', true), current_setting('app.company_id', true)")
        assert all(v in (None, "") for v in cur.fetchone())
    # Tenant SQL is parameterized: identifiers travel as bound parameters, never inside SQL text.
    for value in (str(a), str(forged)):
        assert not any(value in sql for sql, _ in captured), value
    assert any(str(forged) in str(params) for _, params in captured)
    # Database layer: each denied identity reads zero tenant rows even with a forged context.
    for who in (u["USER-B"], revoked, inactive):
        with app_tx(user=who, company=a) as conn:
            for table in TENANT_TABLES:
                assert scalar(conn, f"SELECT count(*) FROM {table} WHERE {'id' if table == 'tfai_company' else 'company_id'} = %s",
                              [a]) == 0, (who.email, table)
