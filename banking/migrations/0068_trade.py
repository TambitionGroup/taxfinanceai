"""Step 7 of the next version: bookkeeping and invoicing (TFAI-DEC-NEXT-007). Schema head 82.

first_run.sql corrects what the comparison with a filed year showed. trade_base.sql holds the tables of the step.
press_run.sql is the list "Match invoices" with its one confirmation, and the names of the copies. mail_run.sql reads the
owner's own Outlook mailbox in two ways, through the server and through the owner's Claude, and connects it.
The package MAIL_INTAKE_V1 says how the owner's Claude does it; like those of 0044 it is held by its sha256.
trade_run.sql holds customers, suppliers, products, sales taxes, the look of the invoices and the lists as CSV.
"""
import hashlib
import json
from pathlib import Path

from django.db import migrations

SQL = Path(__file__).resolve().parent.parent / "sql"


# package.json followed by SKILL.md. A changed package is a new directory with a new version and a later migration.
PACKAGE = SQL.parent.parent / "skills" / "packages" / "MAIL_INTAKE_V1"
PACKAGE_SHA256 = "209f6434fc7f313b21a2c300849e292742c0fa09788fae0433a34426f7108595"


def text(name):
    return (SQL / name).read_text(encoding="utf-8")


def add_package(apps, schema_editor):
    package, says = ((PACKAGE / name).read_bytes() for name in ("package.json", "SKILL.md"))
    if hashlib.sha256(package + says).hexdigest() != PACKAGE_SHA256:
        raise ValueError(f"the package {PACKAGE.name} is not the one of this release")
    spec = json.loads(package) | {"instructions": says.decode("utf-8").strip()}
    with schema_editor.connection.cursor() as cur:
        cur.execute("INSERT INTO public.tfai_skill_template (key, version, spec, sha256, enabled) "
                    "SELECT s ->> 'key', (s ->> 'version')::int, s, encode(sha256(convert_to(s::text, 'UTF8')), 'hex'), true FROM (SELECT %s::jsonb) x (s)", [json.dumps(spec, ensure_ascii=False)])


class Migration(migrations.Migration):
    dependencies = [("banking", "0067_platform_store")]

    operations = [migrations.RunSQL(sql=[text("first_run.sql"), text("trade_base.sql"), text("press_run.sql"), text("mail_run.sql"), text("trade_run.sql"), text("trade_out.sql")], reverse_sql=[text("trade_reverse.sql")]),
                  migrations.RunPython(add_package, migrations.RunPython.noop)]
