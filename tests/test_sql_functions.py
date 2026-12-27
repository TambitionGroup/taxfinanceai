"""Every database function of the product is valid against the present tables and functions.

PostgreSQL checks the body of a function when it is created, not when something it uses changes later: a column that is renamed or a function that gets
another argument leaves the old text in place, and the fault shows only when somebody calls it. This test asks the server to check every body again and
lists all that fail at once."""
import psycopg

from .conftest import super_dsn


def test_every_function_is_valid_against_the_present_schema(bootstrapped):
    bad = []
    with psycopg.connect(super_dsn(), autocommit=True) as c:
        rows = c.execute(
            "SELECT p.oid, p.oid::regprocedure::text, l.lanname FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace JOIN pg_language l ON l.oid = p.prolang "
            "WHERE n.nspname IN ('public', 'tfai_bk') AND l.lanname IN ('sql', 'plpgsql') "
            "AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e') ORDER BY 2").fetchall()
        for oid, name, lang in rows:
            try:
                c.execute("SELECT pg_catalog.fmgr_sql_validator(%s)" if lang == "sql" else "SELECT pg_catalog.plpgsql_validator(%s)", [oid])
            except psycopg.Error as e:
                bad.append(f"{name}: {e.diag.message_primary} ({(e.diag.context or '').splitlines()[0] if e.diag.context else ''}; position {e.diag.internal_position or e.diag.statement_position})")
    assert len(rows) > 1500
    assert bad == [], "\n".join(bad)
