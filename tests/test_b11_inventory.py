"""B-11 route/service/command inventory against the allowlist (T05-09) and the outbound-network
failure mock in every session (T02-08, T04-14). Under Architecture H-1 the MCP tool catalogue is
the production route inventory; the Django URLconf remains only as the local test harness."""
import ast
import re
import socket
from pathlib import Path

import pytest
from django.core.management import get_commands
from django.urls import get_resolver

from . import netguard
from .conftest import super_sql
from .fixtures import make_user
from .mcp import ok
from .test_b03_membership import grant
from .test_b06_proposals import LINES
from .test_b07_ledger import company, entry, posted, snapshot
from .test_h1_sources import register

ROOT = Path(__file__).resolve().parent.parent

# Reviewed allowlist. A new tool fails here until it is reviewed and added.
TOOLS = {  # WP-00 (FU-35, D-04) removed the membership, client-company and provider-policy tools
    "account_list", "account_register", "company_create", "company_list", "draft_preview",
    "event_candidates", "event_confirm", "exception_list", "exception_raise", "exception_resolve", "history",
    "ledger_designate", "manual_record_create", "mapping_create", "match_create", "match_resolve",
    "posting_attest", "posting_instructions", "profile_get",
    "profile_set", "proposal_create", "proposal_decide", "proposal_get", "proposal_history", "proposal_list",
    "proposal_not_actionable", "proposal_reconcile", "proposal_revise", "proposal_submit", "proposal_validate",
    "proposal_withdraw", "readback_evaluate", "readback_list",
    "skill_activate", "skill_delta", "skill_draft", "skill_list", "skill_template_list", "snapshot_get",
    "snapshot_import", "source_batch_open", "source_candidate", "source_get", "source_list", "source_transition",
    "statement_coverage", "statement_get", "statement_import", "task_create", "task_get", "task_list", "task_run_result",
    "task_run_start", "transaction_list", "transfer_pair", "worklist",
    "workpaper_template_list", "workpaper_template_activate", "workpaper_create", "workpaper_line_add",  # B-13
    "workpaper_conclude", "workpaper_get", "workpaper_list", "workpaper_export",
    "checklist_ontario",  # B-14
    "delivery_prepare", "delivery_attest", "delivery_get", "delivery_list",  # B-15
    "task_switch_provider",  # B-17
    "task_checkpoint", "task_cancel", "task_restart", "task_operation", "instructions_get", "skill_test", "skill_release_activate",  # WP-07
    "settings_change_list",  # B-18 (read-only after WP-01)
    "settings_get", "settings_submit", "settings_confirm", "settings_value_confirm",  # WP-01 (FU-4, FU-28)
    "cpa_authorization_record", "cpa_authorization_list", "cpa_authorization_draft",  # WP-01 (FU-23)
    "release_disposition_record", "company_release", "quarantine_status",  # B-19
    "full_export", "company_offboard", "custody_record", "custody_status",  # B-20
    "task_run_result_manual",  # B-23 manual provider
    "export_open", "export_status",  # H-2 I-3
    "reset_request", "reset_status", "reset_preview", "reset_confirm", "reset_cancel",  # WP-09a FU-33 (S12)
    "backup_status",  # WP-09a FU-11 item 0 status view: backup sets and the reset log
    "intake_request", "intake_status", "intake_cancel",  # WP-02 FU-1 on-demand intake (INT-016, YIN-006)
    "agent_bind", "agent_unbind", "drive_root_request",  # WP-02 FU-1 agent binding and Drive roots (OPS-001)
    "company_setup_request",  # OD-080 one-step set-up of a company
    "output_request", "output_list",  # WP-12 FU-36 reports as files in the Owner's Drive
    "requirement_add", "requirement_change", "requirement_list",  # WP-12 FU-38 temporary requirements
    "log_add", "log_correct", "log_close", "log_list",  # WP-12 FU-39 event log
    "employee_set", "employee_sin_set", "payroll_settings_set", "payroll_rates_confirm",  # WP-14 FU-40, FU-41 the set-up of payroll
    "payroll_period_open", "timesheet_record", "payroll_amount_set", "payroll_opening_set", "payroll_calculate",  # WP-14 FU-42, FU-43
    "payslip_return", "payroll_reopen", "payroll_remittance_match", "payroll_entry_propose", "payroll_status",  # WP-14 FU-44 to FU-46
    "invoice_settings_set", "invoice_reconcile", "invoice_list", "invoice_answer", "invoice_correct",  # WP-13 FU-47 to FU-50 the invoice check
    "office_set", "vehicle_set", "vehicle_rate_set", "mileage_record", "cost_entry", "cost_list",  # WP-17 FU-51 to FU-54 home, vehicle, mileage
    "gst_method_set", "gst_prepare", "gst_record", "gst_list",  # WP-18 FU-55 to FU-59 GST/HST returns
    "calendar_list", "calendar_update", "calendar_mark", "calendar_set",  # WP-11 FU-60 to FU-63 tax calendar
    "register_set", "register_list",  # WP-15 FU-64 to FU-72 registers and corporate reports
    "check_list", "client_list", "client_set", "inbox_decide", "inbox_list", "inbox_recheck", "invoice_documents", "invoice_mark", "ledger_mark",
    "office_area_decide", "office_area_list", "year_lock_list", "year_lock_set",
    "ledger_papers", "office_area_set", "processed_list", "device_set", "todo_add", "todo_answer", "todo_close", "todo_list", "year_check", "year_files",  # TFAI-DEC-R1C-001
    "cpa_package", "tax_worksheets",  # WP-16 FU-73 to FU-79 working papers and package for the CPA
    "extraction_submit", "extraction_confirm", "extraction_get",  # WP-03 FU-3 host-path extraction (INT-015)
    "extraction_verify",  # OD-109 the second reading of a bank or card statement
    "reading_choose",  # OD-184 which of two readings of a paper is right, web channel only
    "invoice_press", "invoice_press_confirm", "invoice_collect", "copy_rename",  # TFAI-DEC-NEXT-007 match invoices with one press
    "mail_connection_get", "mail_connection_set", "mail_connection_end", "mail_check", "mail_take", "mail_saved",  # TFAI-DEC-NEXT-007 invoices from the owner's mailbox
    "catalog_list", "catalog_set", "catalog_take", "catalog_csv_add", "catalog_csv_take", "catalog_logo", "catalog_logo_set",  # TFAI-DEC-NEXT-007 customers, suppliers, products, sales taxes, look
    "sale_list", "sale_count", "sale_set", "sale_do",  # TFAI-DEC-NEXT-007 quotes, invoices, recurring invoices, credit notes
    "settle_list", "settle_do", "customer_statement",  # TFAI-DEC-NEXT-007 payments received, refunds, write-offs, statement of account
    "bill_list", "bill_do",  # TFAI-DEC-NEXT-007 bills of suppliers, invoices of customers from a file, what is to be paid
    "entry_list", "entry_do", "entry_propose",  # TFAI-DEC-NEXT-007 all transactions on one page, entries by hand, parts, two lines that belong together, one change for many
    "book_account_list", "book_account_do", "book_check", "bank_files_do", "book_entries_do", "change_over_get", "change_over_do", "book_report", "book_report_make",  # TFAI-DEC-NEXT-007 accounts, reconciliation with each statement, statement files of a bank (OFX, QBO, QFX), year-end entries, change to own books
    "internal_report", "internal_report_make", "internal_report_text", "dividend_get", "dividend_do",  # TFAI-DEC-NEXT-007 internal reports with the comments of the AI, dividends from the plan to the payment that the bank shows
    "dependency_status",  # WP-03 FU-15 dependency state and impact list
    "exception_threshold_set", "exception_disposition", "statement_balance_confirm",  # WP-03 FU-21 exceptions
    "figure_trace",  # WP-03 FU-32 the trace of a workpaper figure and its chain to the source
    "figure_attest",  # WP-03 R1A2-REV-007 (D-46) the user attests an entered figure, web channel only
    "parse_request",  # WP-03 FU-3 the full-bytes parse of statement cells that masking changed
    "fiscal_period_list",  # WP-04 FU-5 the fiscal periods of the selected company and the period of a date
    "intake_run_start", "intake_run_status", "intake_run_close",  # WP-04 FU-16 Yearly-Intake runs
    "coverage_report", "expected_document_mark", "knowledge_regenerate", "knowledge_get",  # WP-04 FU-16 coverage
    "trial_balance_import", "reference_register", "reference_link_record", "reference_list",  # WP-04 FU-16, FU-20
    "opening_baseline_evaluate", "opening_baseline_get",
    "close_checklist", "year_status_transition",  # WP-04 FU-16 §19 (CLS-001) year status and close checklist
    "reconciliation_rules_set", "reconciliation_rules_get",  # WP-05 FU-17 reconciliation rules
    "classification_rule_set", "classification_rules_get", "line_classify", "line_class_history",  # WP-05 B
    "reconciliation_run", "line_fx_record", "reconciliation_report",  # WP-05 C, D, E
    "supplier_document_register", "supplier_document_classify", "supplier_document_propose",  # WP-05 F
    "supplier_document_get",
    "ledger_report_import", "ledger_snapshot_status",  # WP-06 FU-18 A
    "coa_map_get", "coa_gifi_set",  # WP-06 FU-18 B
    "ledger_compare",  # WP-06 FU-18 C
    "ledger_change_request", "ledger_change_list",  # WP-06 FU-18 D
    "cpa_adjustment_record", "cpa_adjustment_list",  # WP-06 FU-18 E
    "chart_account_list", "chart_account_set", "line_confirm_list", "line_confirm", "line_correct", "adjustment_place_set",  # TFAI-DEC-NEXT-002 the ledger
    "line_answer",  # TFAI-DEC-NEXT-003 what a person says about bank lines
    "payroll_approve", "timesheet_submit", "timesheet_decide", "wage_outside_set", "cost_item_enter", "cost_item_review",  # TFAI-DEC-NEXT-003 timesheets, pay runs, office and vehicle costs
    "year_review", "year_review_set",  # TFAI-DEC-NEXT-002 the review of a year
    "fx_rate_list", "fx_rate_set",  # TFAI-DEC-NEXT-003 the exchange rates
    "year_import", "year_import_list", "ledger_reading_confirm", "early_row_answer",  # TFAI-DEC-NEXT-003 the import of a year
    "inbox_check", "inbox_change",  # TFAI-DEC-NEXT-003 changes of the Inbox until the year is closed
    "settings_fill", "account_number_set", "cra_notice_list", "cra_notice_set", "ai_steps",  # TFAI-DEC-NEXT-003 settings from papers, notices of the CRA, work of the AI
    "reconcile_year", "reconcile_list", "difference_explain", "difference_propose", "ledger_account_link",  # TFAI-DEC-NEXT-004 the reconciliation of a year
    "paper_list", "paper_propose", "paper_choose", "paper_make", "cpa_firm_set", "letter_text_set", "tax_compare", "tax_difference_explain",  # TFAI-DEC-NEXT-004 the papers of the CPA and the T2 draft
    "invoice_review", "invoice_series_set",  # TFAI-DEC-NEXT-003 the review of the invoices and their numbers
    "cpa_add", "person_list", "person_end", "holder_offer", "holder_accept", "holder_offer_end", "holder_offer_list",  # TFAI-DEC-NEXT-002 the people of a company and its holder
    "cpa_admit", "cpa_list", "account_suspend", "company_mark_set", "platform_access_set", "platform_access_end", "platform_access_list",  # TFAI-DEC-NEXT-002 the administrator
    "platform_settings", "platform_settings_set", "account_limit_set", "platform_drive_set", "platform_drive_end", "upload_begin", "upload_finish", "document_open", "result_release",  # TFAI-DEC-NEXT-006 the platform
    "terms_set", "message_list", "message_add", "message_draft", "message_approve", "message_seen", "leave_get", "leave_begin", "leave_confirm", "cpa_change_get", "cpa_change", "cpa_change_end",  # TFAI-DEC-NEXT-006 people
    "work_overview", "letter_list", "ai_costs", "ai_key_set", "ai_key_end", "ai_ask", "ai_allowance_set", "ai_price_set", "ai_bill_set", "ai_call_settle", "area_banking", "area_files", "company_document_set",  # TFAI-DEC-NEXT-006 the AI of the platform and the areas
    "decision_list", "decision_confirm", "decision_decline",  # R1B-REV-012 user-reserved decisions (web confirmation)
}
# No product path sends, posts, pays, trades, files, deletes or moves anything (MVP manual actions).
FORBIDDEN = re.compile(r"\b(send|sends|sent|post|posts|pay|pays|payment|trade|trading|file|filing|e-?file|delete|"
                       r"deletes|remove|move|moves|wire|transmit|submit to|e-?mail (?:to|out)|push)\b", re.I)
ROUTES = {"root", "healthz", "login", "logout", "companies", "company_new", "company_home",  # WP-00: no invitation routes
          "source_list", "source_detail", "source_state", "exception_list",
          "exception_resolve", "exception_raise", "history"}
COMMANDS = {"tfai_bootstrap", "tfai_provision_user", "tfai_entitlement", "tfai_account", "tfai_maintenance", "runserver",
            "tfai_backup", "tfai_backup_verify", "tfai_restore",  # B-19 Operator CLI (H-2: no blob integrity check)
            "tfai_drive_login", "tfai_drive_root_register", "tfai_source_verify", "tfai_source_sweep",
            "tfai_source_recover",  # H-2 I-2: the Owner-run custody commands
            "tfai_export_root_init", "tfai_export_write", "tfai_export_finalize",  # H-2 I-3
            "tfai_identity_bind", "tfai_contract", "tfai_epoch_bump", "tfai_rollback_inventory",
            "tfai_rollback_reconcile", "tfai_backup_manifest", "tfai_backup_attest",  # H-2 I-4
            "tfai_drill", "tfai_compliance_decide", "tfai_compliance_reopen", "tfai_deployment_record", "tfai_channel_key",
            "tfai_real_data_admit",  # H-2 I-5
            "tfai_phase1_waiver", "tfai_processed_root_init", "tfai_drive_copy",  # DEV-06H P1
            "tfai_installation",  # TFAI-DEC-NEXT-002: the edition of an installation and its administrator
            "tfai_upgrade_migrate",  # R1a WP-00: release/upgrade.sh (FSD 1.0 FU-14 §17)
            "tfai_settings_render",  # R1a WP-01: the settings rendition Google Doc (OPS-014, FU-28)
            "tfai_bk",  # R1a WP-09a: backup layer administration (FU-7, TFAI-BDR-S3-001)
            "tfai_recover",  # R1a WP-09a: recovery of TFAI-BACKUP-3 sets into a fresh target (FU-8, FU-33 (b))
            "tfai_recovery_run"}  # R1b WP-09b: the steps of the recovery runbook, checked and recorded (OPS-003)
# H-2 I-2: the one outbound network client of the product is the Owner-run Drive client (design rev 6 §4.2), used
# only by Operator CLI commands on the Owner's computer, never by the runtime (the importer check below)
OPERATOR_NETWORK = {"sources/drive.py": {"urllib.error", "urllib.parse", "urllib.request"},
                    "sources/management/commands/tfai_drive_login.py": {"http.server", "urllib.parse"},
                    # H-2 I-5 §11.3: the admission check reads review comments from the GitHub REST API (GET only)
                    "operations/admission.py": {"urllib.error", "urllib.request"},
                    # WP00-REV-002: the Operator egress guard wraps name resolution and socket connection to refuse
                    # every host outside its allowlist; it opens no connection itself (tests/test_wp00_scope_guard.py)
                    "tfai_site/egress.py": {"socket"}}
OPERATOR_CUSTODY_MODULES = {"sources/drive.py", "sources/custody.py"}
PRODUCT_APPS = ("api", "banking", "core", "exceptions", "ledger", "proposals", "skills", "sources", "tenancy", "tfai_site",
                "workpapers", "workspace", "delivery", "operations")
WORKER_LIBS = {"celery", "rq", "dramatiq", "huey", "apscheduler", "django-q", "django-q2", "django-background-tasks",
               "kombu", "redis", "requests", "httpx", "aiohttp", "urllib3", "openai", "anthropic", "boto3"}


def _absolute(rel, node):
    """The absolute module names an import statement can bind (relative imports resolved against ``rel``)."""
    if isinstance(node, ast.Import):
        return {a.name for a in node.names}
    base = node.module or ""
    if node.level:
        pkg = rel.rsplit("/", 1)[0].split("/")
        pkg = pkg[:len(pkg) - (node.level - 1)]
        base = ".".join(pkg + ([node.module] if node.module else []))
    return {base} | {f"{base}.{a.name}" for a in node.names}


@pytest.mark.tid("T05-09")
def test_tool_catalogue_is_the_reviewed_allowlist_with_consistent_functions(bootstrapped):
    rows = super_sql(
        "SELECT t.name, t.fn, t.read_only, t.action, t.description, p.prosecdef, p.provolatile, pg_get_userbyid(p.proowner), "
        "p.proconfig, pg_get_function_identity_arguments(p.oid), pg_get_function_result(p.oid), p.prosrc, l.lanname "
        "FROM tfai_tool t LEFT JOIN pg_proc p ON p.proname = t.fn AND p.pronamespace = 'public'::regnamespace "
        "LEFT JOIN pg_language l ON l.oid = p.prolang")
    assert {r[0] for r in rows} == TOOLS
    for (name, fn, read_only, action, desc, secdef, vol, owner, config, args, result, src, lang) in rows:
        assert fn == f"tfai_tool_{name}" and owner == "tfai_svc", name
        assert secdef is False, name  # SECURITY INVOKER: RLS applies to every tool
        assert config == ["search_path=pg_catalog, pg_temp"] and args == "p jsonb" and result == "jsonb", name
        if read_only:
            assert vol in ("s", "i"), f"{name}: a read-only tool must not be able to write (maintenance)"
        first = re.search(r"tfai_require\('([A-Z_]+)'\)", src)
        assert (first.group(1) if first else None) == action, f"{name}: catalogue action differs from its authority check"
        assert not FORBIDDEN.search(name.replace("_", " ")) and not FORBIDDEN.search(desc), (name, desc)
        assert not re.search(r"dblink|http_|pg_net|COPY .* PROGRAM|lo_export|pg_write", src, re.I), name


@pytest.mark.tid("T05-09")
def test_routes_commands_and_workers_match_the_allowlist():
    names = {p.name for p in get_resolver().url_patterns if getattr(p, "name", None)}
    nested = {p.name for r in get_resolver().url_patterns for p in getattr(r, "url_patterns", []) if getattr(p, "name", None)}
    assert names | nested == ROUTES
    product = {c for c, app in get_commands().items() if app in PRODUCT_APPS}
    assert product == COMMANDS
    deps = {re.split(r"[\[=<>; ]", line.strip(), maxsplit=1)[0].lower()
            for line in (ROOT / "requirements.lock").read_text().splitlines() if line and line[0].isalpha()}
    assert not deps & WORKER_LIBS  # no task queue, scheduler or network client library
    exts = {r[0] for r in super_sql("SELECT extname FROM pg_extension")}
    assert exts <= {"plpgsql", "pgcrypto", "btree_gist"}  # no pg_cron, dblink, http or pg_net (btree_gist: WP-04)
    for app in PRODUCT_APPS:
        for f in (ROOT / app).rglob("*.py"):
            if "migrations" in f.parts:
                continue
            rel = f.relative_to(ROOT).as_posix()
            tree = ast.parse(f.read_text(encoding="utf-8"))
            for node in ast.walk(tree):
                if isinstance(node, (ast.Import, ast.ImportFrom)):
                    mods = [a.name for a in node.names] if isinstance(node, ast.Import) else [node.module or ""]
                    for m in mods:
                        if m in OPERATOR_NETWORK.get(rel, ()):
                            continue  # the reviewed Operator-only Drive client (H-2 I-2), checked below
                        top = m.split(".")[0]
                        assert top not in {"threading", "multiprocessing", "sched", "asyncio", "socket", "urllib",
                                            "http", "smtplib", "ftplib", "requests", "httpx"}, f"{f}: imports {m}"
                    # only the Owner-run custody commands reach the Drive client and the verifier (H-2 §4, §6, §7)
                    if rel not in OPERATOR_CUSTODY_MODULES and not rel.startswith("sources/management/"):
                        assert not _absolute(rel, node) & {"sources.drive", "sources.custody"}, f"{f}: imports custody"
                    # the admission check (GitHub reader) is reached only from the Owner-run Operator commands
                    if rel != "operations/admission.py" and not rel.startswith("operations/management/"):
                        assert "operations.admission" not in _absolute(rel, node), f"{f}: imports admission"


def test_ai_adapters_have_no_network_or_database_access():
    for name in ("adapters.py", "runner.py"):
        tree = ast.parse((ROOT / "skills" / name).read_text(encoding="utf-8"))
        mods = {a.name for n in ast.walk(tree) if isinstance(n, ast.Import) for a in n.names}
        mods |= {n.module or "." for n in ast.walk(tree) if isinstance(n, ast.ImportFrom)}
        assert mods <= {"copy", "adapters", "."}, (name, mods)


# ---------------------------------------------------------------- outbound network mock (T02-08, T04-14)
def test_the_guard_is_installed_and_refuses_outbound_connections():
    assert netguard.installed()
    with netguard.probe():
        with pytest.raises(netguard.OutboundBlocked):
            socket.create_connection(("203.0.113.7", 443), timeout=1)  # TEST-NET-3, never routed
        with pytest.raises(netguard.OutboundBlocked):
            socket.create_connection(("example.invalid", 80), timeout=1)
    with socket.socket() as s:  # loopback stays usable for the local database and harness
        s.bind(("127.0.0.1", 0))


@pytest.fixture(scope="module")
def users(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_b11")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "CPA-A")}
    grant(u["OWNER-A"], "COMPANY_CREATE")
    return {"u": u}


@pytest.mark.tid("T02-08")
def test_processing_sources_makes_no_outbound_call(users):
    fx = company(users)
    u, a = fx["u"], fx["A"]
    before = len(netguard.real_attempts())
    for data, name, media in ((b"Synthetic receipt OFFICE 12.00\n", "r.txt", "text/plain"),
                              (b"date,description,amount,ref\n2026-07-01,Synthetic,1.00,\n", "s.csv", "text/csv"),
                              (b"%PDF-1.4 synthetic", "doc.pdf", "application/pdf")):
        sid = register(u["USER-A"], a, data + name.encode(), name, media,
                       text="Synthetic extracted text" if media == "application/pdf" else None)["source_id"]
        ok(u["USER-A"], "source_get", company_id=a, source_id=sid, include_text=True)
    assert netguard.real_attempts()[before:] == []


@pytest.mark.tid("T04-14")
def test_ledger_readback_and_reconcile_flows_make_no_outbound_call(users):
    fx = company(users)
    before = len(netguard.real_attempts())
    att = posted(fx)
    snap = snapshot(fx, entry(att["key"]))
    assert snap["readbacks"][0]["result"] == "MATCH"
    wrong = posted(fx)
    snapshot(fx, entry(wrong["key"], lines=[dict(LINES[0], amount="3.00"), dict(LINES[1], amount="3.00")]))
    ok(fx["u"]["USER-A"], "readback_list", company_id=fx["A"], proposal_id=wrong["proposal_id"])
    assert netguard.real_attempts()[before:] == []
