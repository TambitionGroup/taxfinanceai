"""The WP-09a allowance in ``ops/db/00_roles.sql`` for an R0 installation beside the backup roles.

Once ``ops/db/10_backup_roles.sql`` has run on a cluster, ``tfai_bk_owner`` is a member of ``tfai_migrator``'s
role set, and R0's role bootstrap refuses any membership of ``tfai_migrator`` other than ``tfai_svc``. An R0 world
(the upgrade tests, and the Owner-run QA script on the QA project after its first WP-09a run) is therefore created
with this release's ``00_roles.sql``, which may differ from R0's only by accepting ``tfai_bk_owner -> tfai_migrator``
and by its usage comment, which gives the passwords through psql's environment instead of ``-v`` (WP-09a build
note §12, review finding W9APW-REV-001).
The R0 schema and data still come from R0's own migrations and code.

    python tools/r0_roles.py --r0 <R0 tree> --release <release tree>

checks that R0's file equals the release's with the WP-09a lines taken out, byte for byte, then writes the release's
file into the R0 tree. Prints R0_ROLES_ALLOWANCE_OK, or exits 2 with E-R0-ROLES and changes nothing.
"""
import argparse
import sys
from pathlib import Path

ROLES = Path("ops/db/00_roles.sql")


# The usage comment: R0's gave the passwords as -v variables on the command line; this release's gives them through
# psql's environment (\getenv). Only these comment lines may differ, exactly as written here.
R0_USAGE = ('-- Usage:\n'
            '--   psql "$TFAI_PG_SUPER_URL" -v ON_ERROR_STOP=1 \\\n'
            '--        -v dbname=tfai -v migrator_password=... -v app_password=... \\\n'
            '--        -f ops/db/00_roles.sql\n')
USAGE = ("-- Usage, with the two passwords in the environment variables TFAI_OPERATOR_DB_PASSWORD and TFAI_DB_PASSWORD,\n"
         "-- never on a command line (ops/install_local.sh runs it this way; R0's install script used -v variables):\n"
         "--   printf '%s\\n' '\\getenv migrator_password TFAI_OPERATOR_DB_PASSWORD' '\\getenv app_password TFAI_DB_PASSWORD' \\\n"
         "--     '\\i ops/db/00_roles.sql' | psql \"$TFAI_PG_SUPER_URL\" -X -v ON_ERROR_STOP=1 -v dbname=tfai\n")


def r0_roles_from(roles: str) -> str:
    """This release's 00_roles.sql with the WP-09a lines taken out and R0's usage comment put back: must equal R0's
    file byte for byte."""
    if roles.count(USAGE) == 1:
        roles = roles.replace(USAGE, R0_USAGE)
    out, skip = [], 0
    for line in roles.splitlines(keepends=True):
        if skip:
            skip -= 1
            continue
        if "WP-09a: the backup owner role" in line:
            skip = 2  # the comment and the two lines of the allowance
            continue
        out.append(line)
    return "".join(out).replace(
        "--   memberships: exactly tfai_svc -> tfai_migrator WITH INHERIT FALSE, SET TRUE (once both exist), and, once\n"
        "--                ops/db/10_backup_roles.sql has run (WP-09a), tfai_bk_owner -> tfai_migrator with the same options;\n",
        "--   memberships: exactly tfai_svc -> tfai_migrator WITH INHERIT FALSE, SET TRUE (once both exist);\n")


def main(argv=None) -> int:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--r0", required=True, type=Path)
    p.add_argument("--release", required=True, type=Path)
    a = p.parse_args(argv)
    r0_file, roles = a.r0 / ROLES, (a.release / ROLES).read_text(encoding="utf-8")
    if r0_file.read_text(encoding="utf-8") != r0_roles_from(roles):
        print("E-R0-ROLES: R0's 00_roles.sql differs from this release's by more than the WP-09a allowance",
              file=sys.stderr)
        return 2
    r0_file.write_text(roles, encoding="utf-8")
    print("R0_ROLES_ALLOWANCE_OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
