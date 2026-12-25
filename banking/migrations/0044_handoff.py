"""WP-07 (TFAI-DEC-R1B-002; FU-6, FU-12, FU-22, FU-23): the work task that one AI host hands to another, the write control of a task, the Skill
packages of the AI hosts with their test, the instructions as versions and one contract for every tool. Schema head 58. Reversible while
no work task and no such Skill version exists."""
import hashlib
import json
from pathlib import Path

from django.db import migrations

BASE = (Path(__file__).resolve().parent.parent / "sql" / "handoff_base.sql").read_text(encoding="utf-8")
RUN = (Path(__file__).resolve().parent.parent / "sql" / "handoff_run.sql").read_text(encoding="utf-8")
OUT = (Path(__file__).resolve().parent.parent / "sql" / "handoff_out.sql").read_text(encoding="utf-8")
REVERSE = (Path(__file__).resolve().parent.parent / "sql" / "handoff_reverse.sql").read_text(encoding="utf-8")
PACKAGES = Path(__file__).resolve().parent.parent.parent / "skills" / "packages"

# The packages of this release and the sha256 of package.json followed by SKILL.md. A changed package is a new directory with a new
# version and a later migration; a file changed in place stops the migration.
RELEASE = {
    "DOCUMENT_INTAKE_V1": "7f24f814f50f03dbacec422629cbdd88de3203d71bc7952231cf675c26f5809a",
    "PAYROLL_RUN_V1": "f006d36d9a59e8ee526880557f5087d9424eafecf23514a0d401b94d32efc228",
    "RECONCILE_MONTH_V1": "0f9042a30dab9f6c4a1bb43dda9f5d92ac5f0853845683a2b235a832a9865427",
    "STATEMENT_INTAKE_V1": "b6c604cc83f30308d2054d9d142e4816dd3d3f9328ef9b13c9db0d0b96cf576e",
    "YEAR_END_CPA_V1": "e066e08dd083c10335aee55cdcd4e9a51a3c430e6b78a9746e7c4bdac10856e5",
}


def add_packages(apps, schema_editor):
    """The packages of the release: skills/packages/<key>/package.json and the instructions in SKILL.md beside it."""
    specs = []
    for key, digest in RELEASE.items():
        package, text = ((PACKAGES / key / name).read_bytes() for name in ("package.json", "SKILL.md"))
        if hashlib.sha256(package + text).hexdigest() != digest:
            raise ValueError(f"the package {key} is not the one of this release")
        specs.append(json.loads(package) | {"instructions": text.decode("utf-8").strip()})
    with schema_editor.connection.cursor() as cur:
        cur.execute("INSERT INTO public.tfai_skill_template (key, version, spec, sha256, enabled) "
                    "SELECT s ->> 'key', (s ->> 'version')::int, s, encode(sha256(convert_to(s::text, 'UTF8')), 'hex'), true "
                    "FROM jsonb_array_elements(%s::jsonb) s", [json.dumps(specs, ensure_ascii=False)])


class Migration(migrations.Migration):
    dependencies = [("banking", "0043_cpa_package")]
    operations = [migrations.RunSQL(sql=[BASE, RUN, OUT], reverse_sql=[REVERSE]),
                  migrations.RunPython(add_packages, migrations.RunPython.noop)]
