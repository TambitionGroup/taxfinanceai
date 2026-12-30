"""WP-01 the product never deletes on its own (FSD 1.0 FU-33 (a), D-07; NFR-013 (1), (2); (4) is T12-06).

Static check, run with every build: a DELETE, TRUNCATE, DROP TABLE, DROP SCHEMA, DROP COLUMN or a schema operation that
removes a model or field is allowed only where this file names it with its reason: in an installed function (the
database the suite installed) or in a forward migration (Django's migration graph, SQL files included). The R1a
allow-list holds only technical tables that expire by design, the B-19 restore into an empty install and two R0
migration steps; the Owner reset, archive and delete and the backup rotation join it with WP-09a. Reverse migrations
are a rollback path, not product behaviour, and are not read. A planted function and a planted migration fail the
check. The only scheduled jobs are the two time triggers of the K4 backup agent in the Owner's Google account
(WP-09a; TFAI-BDR-S3-001 §4, FSD FU-7, D-07), the one-off intake run (WP-02) and the Worker's one daily run of the tax
calendar (WP-11, FU-61), which records deadlines and reminders and deletes nothing. The K4 agent moves to the Drive trash
only the backup sets that K3's retention names after K3 logged each pruning."""
import json
import re
from pathlib import Path

import psycopg
import pytest
from django.db import migrations
from django.db.migrations.loader import MigrationLoader

from .conftest import super_dsn, super_sql

ROOT = Path(__file__).resolve().parent.parent

REMOVES = re.compile(r"\bDELETE\s+FROM\s+(?:ONLY\s+)?(?:public\.)?\"?(?P<del>[a-z_0-9%]+)"
                     r"|(?<!BEFORE )(?<!AFTER )(?<!OR )\bTRUNCATE\b|\bDROP\s+(?:TABLE|SCHEMA|DATABASE|OWNED)\s+(?:IF\s+EXISTS\s+)?(?P<drop>[a-z_0-9.]*)"
                     r"|\bDROP\s+COLUMN\b", re.I)

# Tables whose rows expire by design; none holds a business record, a source, a log or a backup.
TECHNICAL = {
    "tfai_call_entry": "per-call entry handshake of tfai_api_call (R23), kept one hour",
    "tfai_call_verified": "per-call verified credential and channel of tfai_api_call (R1A2-REV-001), kept one hour",
    "tfai_channel_nonce": "MCP channel replay window (R25), kept ten minutes",
    "tfai_web_login": "web sign-in state (R22, R23), kept ten minutes",
    "tfai_op_operation_txn": "Operator operation binding of one transaction (R23), kept one day",
    "tfai_agent_nonce": "agent request replay window (WP-09a, FSD FU-1), kept ten minutes",
    "tfai_store_ticket": "single-use ticket that opens a file of the platform's Drive (TFAI-DEC-NEXT-006), good for one minute, kept one hour",
    "tfai_registration": "a person who signed in and has not registered yet (TFAI-DEC-NEXT-006), good for fifteen minutes",
}
FUNCTIONS = {
    "tfai_op_truncate": "B-19 restore into a fresh install: operations/backup.py restore first checks that the instance "
                        "has no user and no company; executable by no application role",
    # WP-09a backup rotation (TFAI-BDR-S3-001 §4): the staging table tfai_bk.backup_part holds only ciphertext copies
    # of one backup set; no business row is removed. Executable by the tfai_backup login only.
    "tfai_bk.release": "staging copy of a COMPLETE set, after K4 re-verified the whole set in the Owner's Drive "
                       "(marker, manifest and every part hash equal; E-BK-DRIVE-NOT-VERIFIED otherwise)",
    "tfai_bk.begin": "staging ciphertext left by an ABANDONED set (agent revoked), before the next set is made",
    # WP-09a recovery (TFAI-BDR-S3-001 §10): the restore transaction into a fresh isolated target clears the target's
    # own install-time rows before loading the set. It runs only after tfai_bk.restore_begin recorded the one attempt
    # this database may ever hold, which refuses a database holding a user, a company or an earlier attempt.
    "tfai_bk.restore_prepare": "the fresh target's own tables, in the one restore transaction (E-RECOVER-TARGET-NOT-EMPTY "
                               "and E-RECOVER-TARGET-USED otherwise)",
    "tfai_bk.company_restore_begin": "one company restored alone (TFAI-DEC-NEXT-006): its present rows give way to those of the set in the "
                                     "same transaction, which fails when a row differs or a row of another company would change",
    # WP-09a increment D2, the Owner's reset and deletion of one company (FSD FU-33 (b) step 6, (c)): the only clearing
    # of business rows. Reached only from the second confirmation (tfai_reset_confirm_do), executable by tfai_svc alone.
    "tfai_bk.reset_execute": "the rows of one company that its restore-verified snapshot holds, in the confirming "
                             "transaction after the stale check (E-RESET-STALE-BACKUP otherwise); the cleared counts "
                             "equal the snapshot's and nothing of the company is left (E-RESET-RESIDUE otherwise)",
}
MIGRATION_STEPS = {
    ("sources", "0005_h2_custody", "DELETE FROM public.tfai_tool"): "catalogue rows of the retired upload tools (H-2)",
    ("sources", "0005_h2_custody", "DROP TABLE public.tfai_source_blob"):
        "H-2 §12: the pre-H-2 content-store registry is dropped only when empty, otherwise quarantined",
    ("tenancy", "0013_wp00_single_user", "DELETE FROM public.tfai_tool"): "catalogue rows of the tools OR-13 removed",
    ("proposals", "0004_wp01_settings", "DELETE FROM public.tfai_tool"):
        "catalogue rows of settings_change_propose and settings_change_decide (OR-13, replaced by the settings tools)",
    ("operations", "0006_h2_r22_corrections", "DELETE FROM public.tfai_web_login"): TECHNICAL["tfai_web_login"],
    ("operations", "0012_wp09a_backup", "TRUNCATE"):
        "the TRUNCATE privilege on the staging table tfai_bk.backup_part, granted to the backup owner for the two "
        "rotation steps above; nothing is removed by the migration",
}


def function_findings(rows):
    """``rows``: (name, source) of the installed functions. Every removal outside the allow-list."""
    out = []
    for name, src in rows:
        for m in REMOVES.finditer(src or ""):
            if (m.group("del") or "").lower() in TECHNICAL or name in FUNCTIONS:
                continue
            out.append((name, " ".join(m.group(0).split())))
    return out


def installed_functions(sql):
    """Functions of the product schemas (public by bare name, tfai_bk qualified) with their source text."""
    return sql("SELECT CASE n.nspname WHEN 'public' THEN p.proname::text ELSE n.nspname || '.' || p.proname END, "
               "p.prosrc FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace "
               "JOIN pg_language l ON l.oid = p.prolang WHERE n.nspname IN ('public', 'tfai_bk') "
               "AND l.lanname IN ('plpgsql', 'sql') ORDER BY 1")


def forward_sql(op):
    """The SQL a migration operation runs forward, without function bodies (those are checked installed)."""
    if isinstance(op, migrations.SeparateDatabaseAndState):
        for inner in op.database_operations:
            yield from forward_sql(inner)
    elif isinstance(op, migrations.RunSQL):
        for stmt in (op.sql if isinstance(op.sql, (list, tuple)) else [op.sql]):
            text = stmt[0] if isinstance(stmt, (list, tuple)) else stmt
            text = re.sub(r"\bAS\s+\$(\w*)\$.*?\$\1\$", "AS $$ $$", text, flags=re.S | re.I)
            yield re.sub(r"--[^\n]*", "", text)


def migration_findings(graph):
    """``graph``: {(app, name): Migration}. Every removal step outside the allow-list."""
    out = []
    for (app, name), mig in sorted(graph.items()):
        for op in mig.operations:
            if isinstance(op, (migrations.DeleteModel, migrations.RemoveField)):
                out.append((app, name, type(op).__name__))
            for text in forward_sql(op):
                for m in REMOVES.finditer(text):
                    head = " ".join(m.group(0).split())
                    if (app, name, head) not in MIGRATION_STEPS:
                        out.append((app, name, head))
    return out


def product_graph():
    loader = MigrationLoader(None, ignore_no_migrations=True)
    return {k: m for k, m in loader.disk_migrations.items() if (ROOT / k[0]).is_dir()}


@pytest.mark.req("NFR-013")
def test_installed_functions_remove_rows_only_where_allowed(bootstrapped):
    assert function_findings(installed_functions(super_sql)) == []
    # the allow-list is current: every entry still matches the code
    names = {n for n, src in installed_functions(super_sql) if REMOVES.search(src or "")}
    assert set(FUNCTIONS) <= names
    used = {m.group("del").lower() for _, src in installed_functions(super_sql) for m in REMOVES.finditer(src or "")
            if m.group("del")}
    assert set(TECHNICAL) == used & set(TECHNICAL)
    # no application role can run the restore truncation
    for role in ("tfai_app", "tfai_migrator"):  # tfai_svc owns it
        assert super_sql("SELECT has_function_privilege(%s, 'public.tfai_op_truncate(text[])', 'EXECUTE')",
                         [role])[0][0] is False, role
        # the rotation steps: tfai_bk_owner owns them; no login executes them directly
        for fn in ("tfai_bk.release(uuid, uuid, jsonb)", "tfai_bk.begin(uuid, integer)"):
            assert super_sql("SELECT has_function_privilege(%s, %s, 'EXECUTE')", [role, fn])[0][0] is False, (role, fn)
    # the reset executor: only the product function owner (the second confirmation) executes it
    for role, may in (("tfai_app", False), ("tfai_migrator", False), ("tfai_backup", False), ("tfai_svc", True)):
        assert super_sql("SELECT has_function_privilege(%s, 'tfai_bk.reset_execute(uuid)', 'EXECUTE')",
                         [role])[0][0] is may, role
    callers = {r[0] for r in super_sql("SELECT p.oid::regprocedure::text FROM pg_proc p "
                                       "WHERE p.prosrc ~ 'tfai_bk\\.reset_execute\\M'")}
    assert callers == {"tfai_reset_confirm_do(jsonb)"}, callers
    # the tfai_backup login reaches them only through the signed tools (FSD FU-1: a valid agent signature first)
    for fn in ("tfai_bk.release(uuid, uuid, jsonb)", "tfai_bk.begin(uuid, integer)"):
        assert super_sql("SELECT has_function_privilege('tfai_backup', %s, 'EXECUTE')", [fn])[0][0] is False, fn
    for fn in ("tfai_bk.agent_backup_release(jsonb, jsonb, text)", "tfai_bk.agent_backup_begin(jsonb, jsonb, text)"):
        assert super_sql("SELECT has_function_privilege('tfai_backup', %s, 'EXECUTE')", [fn])[0][0] is True, fn


@pytest.mark.req("NFR-013")
def test_a_planted_deleting_function_fails_the_check(bootstrapped):
    with psycopg.connect(super_dsn()) as c:
        with c.transaction(force_rollback=True):
            c.execute("CREATE FUNCTION public.tfai_zz_planted() RETURNS void LANGUAGE plpgsql AS "
                      "$fn$ BEGIN DELETE FROM public.tfai_txn_line WHERE false; END $fn$")
            c.execute("CREATE FUNCTION public.tfai_zz_planted_truncate() RETURNS void LANGUAGE sql AS "
                      "$fn$ TRUNCATE public.tfai_audit_event $fn$")
            c.execute("CREATE FUNCTION public.tfai_zz_planted_dynamic() RETURNS void LANGUAGE plpgsql AS "
                      "$fn$ BEGIN EXECUTE format('DELETE FROM %I WHERE false', 'tfai_txn_line'); END $fn$")
            rows = c.execute("SELECT p.proname, p.prosrc FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace "
                             "WHERE n.nspname = 'public' AND p.proname LIKE 'tfai_zz_planted%'").fetchall()
    assert sorted(function_findings(rows)) == [("tfai_zz_planted", "DELETE FROM public.tfai_txn_line"),
                                               ("tfai_zz_planted_dynamic", "DELETE FROM %I"),
                                               ("tfai_zz_planted_truncate", "TRUNCATE")]


@pytest.mark.req("NFR-013")
def test_forward_migrations_remove_rows_only_where_allowed():
    graph = product_graph()
    assert ("proposals", "0004_wp01_settings") in graph and ("sources", "0007_wp01_masking") in graph
    findings = migration_findings(graph)
    assert findings == [], findings
    found = {(app, name, " ".join(m.group(0).split())) for (app, name), mig in graph.items() for op in mig.operations
             for text in forward_sql(op) for m in REMOVES.finditer(text)}
    assert set(MIGRATION_STEPS) <= found  # every allowed step still exists


@pytest.mark.req("NFR-013")
def test_a_planted_migration_that_deletes_fails_the_check():
    guard = "CREATE TRIGGER g BEFORE TRUNCATE ON public.tfai_audit_event FOR EACH STATEMENT EXECUTE FUNCTION f();"
    planted = type("Migration", (migrations.Migration,), {"operations": [
        migrations.RunSQL(sql=[guard]),  # a trigger on TRUNCATE guards against removal: not a finding
        migrations.RunSQL(sql=["DELETE FROM public.tfai_exception WHERE status = 'RESOLVED';"], reverse_sql=[""]),
        migrations.RunSQL(sql="ALTER TABLE public.tfai_txn_line DROP COLUMN description;"),
        migrations.RunSQL(sql=["DROP TABLE IF EXISTS public.tfai_audit_event;"]),
        migrations.RemoveField("sourcerecord", "size_bytes"),
    ]})("0099_planted", "sources")
    assert migration_findings({("sources", "0099_planted"): planted}) == [
        ("sources", "0099_planted", "DELETE FROM public.tfai_exception"), ("sources", "0099_planted", "DROP COLUMN"),
        ("sources", "0099_planted", "DROP TABLE IF EXISTS public.tfai_audit_event"),
        ("sources", "0099_planted", "RemoveField")]
    # an allowed step under another migration's name is not allowed
    moved = type("Migration", (migrations.Migration,), {"operations": [
        migrations.RunSQL(sql=["DELETE FROM public.tfai_tool WHERE name = 'x';"])]})("0099_moved", "tenancy")
    assert migration_findings({("tenancy", "0099_moved"): moved}) == [("tenancy", "0099_moved",
                                                                       "DELETE FROM public.tfai_tool")]


@pytest.mark.req("NFR-013")
def test_the_only_scheduled_jobs_are_the_k4_backup_triggers_the_one_off_intake_run_and_the_daily_calendar():
    # WP-02: the intake module adds one one-off trigger (60 s after a signed wake-up or as a follow-up), never a
    # recurring one; its effect is RECORD and it deletes nothing (tests/test_wp02_k4.py checks the script statically)
    guard = json.loads((ROOT / "governance" / "TFAI_Scope_Guard.json").read_text(encoding="utf-8"))
    assert set(guard["scheduled_jobs"]) == {"agent-trigger:k4/backup.js:tfaiBackupNight", "agent-trigger:k4/backup.js:tfaiBackupContinue",
                                            "agent-trigger:k4/intake.js:tfaiIntakeRun", "cron:0 1,4,10,22 * * *", "cron:*/10 * * * *", "worker-scheduled:app.js"}
    agent = sorted(p.relative_to(ROOT).as_posix() for p in (ROOT / "agent").rglob("*.js"))
    assert agent == ["agent/k4/backup.js", "agent/k4/desk.js", "agent/k4/intake.js", "agent/k4/reader.js"]
    assert "newTrigger" not in (ROOT / agent[1]).read_text(encoding="utf-8")  # WP-12: the desk runs inside the other two
    assert not re.search(r"newTrigger|Drive|UrlFetch|PropertiesService", (ROOT / agent[3]).read_text(encoding="utf-8"))  # step 4: the reader of text in a PDF only calculates
    assert re.findall(r"newTrigger\(\s*([^)]*)\)", (ROOT / agent[0]).read_text(encoding="utf-8")) == [
        "'tfaiBackupNight'", "'tfaiBackupContinue'"]
    intake = (ROOT / agent[2]).read_text(encoding="utf-8")
    assert re.findall(r"newTrigger\(\s*([^)]*)\)", intake) == ["'tfaiIntakeRun'"] * 3
    assert re.findall(r"newTrigger\('tfaiIntakeRun'\)([^;]*?)\.create\(\)", intake) == [
        ".timeBased().after(TFAI_IN.AFTER_MS)", ".timeBased().after(TFAI_IN.AFTER_MS)",
        ".timeBased().after(seconds * 1000)"]  # TFAI-DEC-R1C-001: one run a few minutes later, for the reminder to a client
    toml = (ROOT / "worker" / "wrangler.toml").read_text(encoding="utf-8")
    # WP-11 (FU-61): one timer of the Worker: the exchange rates (next version, step 4), and the jobs of the platform's storage (step 6; what it moves to the trash was put there by a person's own command), and once a day these three calls and no other; the second timer (step 6) does the work of the AI that the server calls, and goes on with a run of the storage that stopped at its limit; none of them removes anything
    assert re.findall(r"^crons\s*=.*$", toml, re.M) == ['crons = ["0 1,4,10,22 * * *", "*/10 * * * *"]']
    handlers = {f.name: re.findall(r"\bscheduled\s*[(:]", f.read_text(encoding="utf-8")) for f in (ROOT / "worker" / "src").glob("*.js")}
    assert {k: len(v) for k, v in handlers.items() if v} == {"app.js": 1}
    body = re.search(r"async scheduled\(event, workerEnv, ctx\) \{(.*?)\n    \},", (ROOT / "worker" / "src" / "app.js").read_text(encoding="utf-8"), re.S)[1]
    assert re.findall(r"\n\s+await ([^;]+);", body) == ["workerEnv.OAUTH_KV.delete(STORE_DUE)", "storeOf(workerEnv, ctx).run({ jobs: 40, ms: 120_000 })", "aiOf(workerEnv, ctx).run()", "rates(workerEnv, ctx)", "storeOf(workerEnv, ctx).run({ check: daily })", "job.tick()", "job.sync('DAILY')", "waker(workerEnv, ctx, workerEnv.PUBLIC_ORIGIN).desk()"]
    sent = re.findall(r"jsonb_build_object\('type', '([a-z_]+)'", (ROOT / "banking" / "sql" / "calendar_run.sql").read_text(encoding="utf-8"))
    assert set(sent) == {"project_add", "section_add", "item_add", "item_update", "item_close", "item_uncomplete", "note_add"}
    assert "plan.commands" in (worker := (ROOT / "worker" / "src" / "todoist.js").read_text(encoding="utf-8")) and "type:" not in worker  # it sends the plan only
    assert not [f for f in super_sql("SELECT proname, prosrc FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND (proname LIKE 'tfai\\_calendar%%' OR proname LIKE 'tfai\\_todo%%')")
                if REMOVES.search(f[1])]
